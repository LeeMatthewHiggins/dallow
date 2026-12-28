import 'dart:io';

import 'package:dallow/src/analysis.dart';
import 'package:dallow/src/config/dallow_config.dart';
import 'package:dallow/src/config/source_scope.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/fix/declarations.dart';
import 'package:dallow/src/fix/line_patch.dart';
import 'package:dallow/src/fix/manifest.dart';
import 'package:dallow/src/gate/suppression.dart';
import 'package:dallow/src/util/dart_files.dart';
import 'package:path/path.dart' as p;
import 'package:pubspec_parse/pubspec_parse.dart';

/// A preview of conservative fixes for a single package.
class FixPlan {
  FixPlan._(this._root, this._sources, this._patches);

  final String _root;
  final Map<String, String> _sources;
  final List<LinePatch> _patches;

  bool get isEmpty => _patches.isEmpty;

  /// The complete proposed changes, without writing to disk.
  String get diff => _patches.map((patch) => patch.diff()).join();

  /// Returns false if the package changed during analysis. A change in a
  /// different file could introduce a use of a previously unused dependency.
  bool apply() {
    final snapshot = _snapshot(_root);
    if (snapshot.linked && _patches.any((p) => p.path == _manifest)) {
      return false;
    }
    final latest = snapshot.files;
    if (latest.length != _sources.length) return false;
    for (final entry in _sources.entries) {
      if (entry.value != latest[entry.key]) return false;
    }
    return _patches.every((patch) => patch.apply(_root));
  }
}

/// Plans edits to unused dependencies and unreferenced private declarations.
/// Settings, generated-code exclusions and inline suppressions are honoured.
Future<FixPlan> planFixes(String rootPath) async {
  final root = Directory(rootPath).resolveSymbolicLinksSync();
  final snapshot = _snapshot(root);
  final sources = snapshot.files;
  final manifest = sources[_manifest];
  if (manifest == null) {
    throw ConfigException('Expected a regular $_manifest in $root.');
  }
  _validateManifest(manifest);
  final config = DallowConfig.forPackage(root).overriddenBy(
    reportGenerated: false,
  );
  final findings = await analyze(
    root,
    checks: {Check.deadCode, Check.dependencies},
    allowUnresolved: true,
    config: config,
  );
  final dead = <String, Set<DeadSymbol>>{};
  final unused = <String>{};
  for (final finding in _fixCandidates(root, config, findings)) {
    final symbol = finding.symbol;
    final file = finding.file;
    if (symbol == null || file == null) continue;
    if (finding.kind == CheckKind.unusedDependency) unused.add(symbol);
    if (finding.kind != CheckKind.deadCode || !sources.containsKey(file)) {
      continue;
    }
    (dead[file] ??= {}).add((symbol: symbol, line: finding.line!));
  }
  final patches = [...await declarationPatches(root, sources, dead)];
  if (!snapshot.linked && unused.isNotEmpty) {
    _planManifest(patches, sources, unused);
  }
  return FixPlan._(root, sources, patches);
}

void _planManifest(
  List<LinePatch> patches,
  Map<String, String> sources,
  Set<String> unused,
) {
  // Protect asset literals and other uses in the code that will remain.
  // A literal in a removed declaration must not require another fix run.
  final retained = {
    ...sources,
    for (final patch in patches) patch.path: patch.result,
  };
  final removable = unused.where((name) => !_hasOtherUse(name, retained));
  final yaml = manifestPatch(sources[_manifest]!, removable.toSet());
  if (yaml.isEmpty) return;
  _validateManifest(yaml.result);
  patches.add(yaml);
}

// An unused file is one report entry. Consider each private declaration
// separately so its own suppression and dead-code rule still protect it.
Iterable<Finding> _fixCandidates(
  String root,
  DallowConfig config,
  List<Finding> findings,
) sync* {
  yield* findings;
  final grouped = findings.expand((f) => f.groupedFindings);
  if (grouped.isEmpty) return;
  final scope = SourceScope(root: root, config: config);
  final enabled = grouped.where((f) => scope.levelFor(f) != RuleLevel.off);
  yield* const SuppressionScanner().scan(root).apply(enabled.toList());
}

void _validateManifest(String text) {
  try {
    Pubspec.parse(manifestContent(text));
  } on Exception catch (e) {
    throw ConfigException('Invalid $_manifest: $e');
  }
}

bool _hasOtherUse(String name, Map<String, String> sources) {
  for (final entry in sources.entries) {
    final text = entry.value;
    if (text.contains('package:$name/') || text.contains('packages/$name/')) {
      return true;
    }
    if (_mentionsPackage(entry.key, text, name)) return true;
  }
  return false;
}

bool _mentionsPackage(String path, String text, String name) {
  if (path == _manifest) return false; // Checked structurally in manifestPatch.
  if (path.endsWith('.yaml')) return text.contains(name);
  // Image.asset(..., package: 'theme_assets') and similar APIs do not
  // require an import. The literal may also be stored in a named constant.
  return text.contains("'$name'") || text.contains('"$name"');
}

const _manifest = 'pubspec.yaml';
const List<String> _settings = [
  _manifest,
  'analysis_options.yaml',
  'build.yaml',
  'l10n.yaml',
  'pubspec_overrides.yaml',
];

// A skipped link can hide the only use of a dependency. In that case,
// leave the manifest alone without ever reading through a symlink.
({Map<String, String> files, bool linked}) _snapshot(String root) {
  var linked = false;
  final paths = listDartFiles(
    root,
    onLink: (link) {
      if (link.path.endsWith('.dart') ||
          _settings.contains(p.basename(link.path)) ||
          FileSystemEntity.typeSync(link.path) ==
              FileSystemEntityType.directory) {
        linked = true;
      }
    },
  );
  final files = <String, String>{};
  for (final path in [
    ...paths,
    for (final name in _settings) p.join(root, name),
    ?DallowConfig.pathForPackage(root),
  ]) {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file) {
      files[p.relative(path, from: root)] = LinePatch.read(File(path));
    }
  }
  return (files: files, linked: linked);
}
