import 'dart:io';

import 'package:checked_yaml/checked_yaml.dart';
import 'package:path/path.dart' as p;
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:yaml/yaml.dart';

/// How a workspace's member packages were discovered from a root.
enum DiscoveryStrategy {
  /// A `melos.yaml` with `packages:` globs.
  melos,

  /// A pub-workspace root: a `pubspec.yaml` carrying a `workspace:` list.
  pubWorkspace,

  /// Fallback: every nested `pubspec.yaml` found by walking the tree.
  nested,
}

/// The member packages discovered under a root, and how they were found.
class WorkspaceDiscovery {
  const WorkspaceDiscovery(this.strategy, this.packageRoots);

  final DiscoveryStrategy strategy;

  /// Absolute, normalised package-root directories, sorted and de-duplicated.
  /// A directory qualifies as a package root iff it contains a `pubspec.yaml`.
  final List<String> packageRoots;
}

/// Directories that never contain source packages we want to scan. Skipped
/// both when walking for nested packages and when expanding melos globs, so a
/// plugin pubspec copied into `.symlinks/` or a generated package under
/// `.dart_tool/` is not mistaken for a member package.
const _skippedDirs = {
  '.dart_tool',
  '.git',
  '.fvm',
  'build',
  'node_modules',
  '.symlinks',
  '.plugin_symlinks',
};

/// Scans [root] for member packages, choosing a strategy in priority order:
///
/// 1. a `melos.yaml` whose `packages:` globs select the members;
/// 2. a pub-workspace root whose `pubspec.yaml` lists members under
///    `workspace:`;
/// 3. otherwise, every nested `pubspec.yaml` reachable from [root] (including
///    [root] itself when it is a package).
///
/// The walk skips build, tooling and symlink directories so generated or
/// mirrored pubspecs are never treated as members.
WorkspaceDiscovery discoverWorkspace(String root) {
  final normalisedRoot = p.normalize(p.absolute(root));
  return _declaredWorkspace(normalisedRoot) ??
      WorkspaceDiscovery(
        DiscoveryStrategy.nested,
        _findNestedPackages(normalisedRoot),
      );
}

/// Whether [root] explicitly includes [packageRoot] as a pub or melos
/// workspace member. Ancestor config lookup must not infer membership from
/// an arbitrary nested directory.
bool isWorkspaceMember(String root, String packageRoot) =>
    _declaredWorkspace(root)?.packageRoots.contains(packageRoot) ?? false;

WorkspaceDiscovery? _declaredWorkspace(String normalisedRoot) {
  final melos = File(p.join(normalisedRoot, 'melos.yaml'));
  if (melos.existsSync()) {
    final config = _melosGlobs(melos.readAsStringSync());
    if (config.packages.isNotEmpty) {
      return WorkspaceDiscovery(
        DiscoveryStrategy.melos,
        _expandGlobs(normalisedRoot, config.packages, config.ignore),
      );
    }
  }

  final rootPubspec = File(p.join(normalisedRoot, 'pubspec.yaml'));
  if (rootPubspec.existsSync()) {
    final members = _workspaceMembers(rootPubspec.readAsStringSync());
    if (members.isNotEmpty) {
      final roots = <String>[];
      for (final relative in members) {
        final dir = p.normalize(p.join(normalisedRoot, relative));
        if (File(p.join(dir, 'pubspec.yaml')).existsSync()) roots.add(dir);
      }
      return WorkspaceDiscovery(
        DiscoveryStrategy.pubWorkspace,
        _sortUnique(roots),
      );
    }
  }

  return null;
}

class _MelosConfig {
  const _MelosConfig(this.packages, this.ignore);
  final List<String> packages;
  final List<String> ignore;
}

_MelosConfig _melosGlobs(String yamlSource) {
  final doc = loadYaml(yamlSource);
  if (doc is! YamlMap) return const _MelosConfig([], []);
  return _MelosConfig(_stringList(doc['packages']), _stringList(doc['ignore']));
}

/// The `workspace:` member paths of a pub-workspace root pubspec, or empty when
/// the field is absent. `pubspec_parse` exposes this as a list of relative
/// paths (not globs).
List<String> _workspaceMembers(String yamlSource) {
  try {
    return Pubspec.parse(yamlSource).workspace ?? const [];
  } on ParsedYamlException {
    // Fall back to nested discovery so the dependency check can report
    // the root manifest error and still inspect the other packages.
    return const [];
  }
}

List<String> _stringList(Object? node) {
  if (node is! YamlList) return const [];
  return node.whereType<String>().toList();
}

/// Finds every package root matching one of [globs] (and matching none of
/// [ignore]) by walking [root]. Globs are matched against each candidate's
/// path relative to [root], using `/` separators regardless of platform.
List<String> _expandGlobs(
  String root,
  List<String> globs,
  List<String> ignore,
) {
  final include = globs.map(_globToRegExp).toList();
  final exclude = ignore.map(_globToRegExp).toList();
  final matched = <String>[];

  for (final dir in _allPackageDirs(root)) {
    final relative = p.relative(dir, from: root);
    final posix = p.split(relative).join('/');
    final isMember =
        include.any((re) => re.hasMatch(posix)) &&
        !exclude.any((re) => re.hasMatch(posix));
    if (isMember) matched.add(dir);
  }

  return _sortUnique(matched);
}

/// All package-root directories (containing a `pubspec.yaml`) reachable from
/// [root], excluding [root] itself — melos and pub workspaces enumerate
/// members beneath the root, never the root package.
List<String> _allPackageDirs(String root) {
  final dirs = _findNestedPackages(root);
  return dirs.where((dir) => p.normalize(dir) != p.normalize(root)).toList();
}

/// Walks [root] collecting every directory that contains a `pubspec.yaml`,
/// including [root] itself. Skipped directories ([_skippedDirs]) are not
/// descended into, so mirrored or generated pubspecs are never collected.
List<String> _findNestedPackages(String root) {
  final result = <String>[];
  final start = Directory(root);
  if (!start.existsSync()) return const [];

  final stack = <Directory>[start];
  while (stack.isNotEmpty) {
    final dir = stack.removeLast();
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync()) {
      result.add(p.normalize(dir.path));
    }
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      if (_skippedDirs.contains(p.basename(entity.path))) continue;
      stack.add(entity);
    }
  }
  return _sortUnique(result);
}

List<String> _sortUnique(List<String> paths) {
  final unique = paths.map(p.normalize).toSet().toList()..sort();
  return unique;
}

/// Thrown when a workspace include/ignore glob uses a construct outside the
/// supported subset (`*`, `**`, `?`, and `{a,b}` brace alternation).
///
/// Surfaced loudly — rather than silently treating the unknown construct as a
/// literal — because a literal that matches nothing would under-scan a monorepo
/// and produce a falsely-clean report: the exact failure `--recursive` exists
/// to prevent.
class UnsupportedGlobException implements Exception {
  UnsupportedGlobException(this.glob, this.reason);

  /// The offending glob, verbatim from the workspace config.
  final String glob;

  /// Why it could not be translated (human-readable).
  final String reason;

  @override
  String toString() =>
      'Unsupported workspace glob "$glob": $reason. Supported '
      'syntax is *, **, ?, and {a,b} brace alternation.';
}

/// Converts a melos-style glob to an anchored [RegExp]. Supports `*` (any run
/// of characters except `/`), `**` (any characters, including `/`), `?` (a
/// single non-`/` character) and `{a,b,c}` brace alternation (expanded to a
/// `(?:a|b|c)` group) — the subset melos package globs use.
///
/// Any other glob metacharacter — a character class (`[`/`]`) or an unbalanced
/// brace — throws [UnsupportedGlobException]. Translating such a glob to a
/// literal would let it silently match nothing and under-scan the workspace,
/// so it is refused rather than dropped.
RegExp _globToRegExp(String glob) => _GlobTranslator(glob).translate();

class _GlobTranslator {
  _GlobTranslator(this._glob);

  static const _regExpMetacharacters = r'\^$.|+()';
  static const _pathSeparator = '/';

  final String _glob;
  final StringBuffer _pattern = StringBuffer('^');
  int _braceDepth = 0;
  int _index = 0;

  RegExp translate() {
    for (_index = 0; _index < _glob.length; _index++) {
      _translate(_glob[_index]);
    }
    if (_braceDepth != 0) {
      throw UnsupportedGlobException(_glob, 'unbalanced "{"');
    }
    _pattern.write(r'$');
    return RegExp(_pattern.toString());
  }

  void _translate(String char) {
    switch (char) {
      case '*':
        _star();
      case '?':
        _pattern.write('[^/]');
      case '{':
        _braceDepth++;
        _pattern.write('(?:');
      case '}':
        _closeBrace();
      case '[' || ']':
        throw UnsupportedGlobException(
          _glob,
          'character classes ("[…]") are not supported',
        );
      default:
        _literal(char);
    }
  }

  /// `*` matches within one path segment and `**` across segments. `**/`
  /// also matches zero leading segments, so `**/example` matches `example`.
  void _star() {
    if (_next != '*') {
      _pattern.write('[^/]*');
      return;
    }
    _index++;
    if (_next != _pathSeparator) {
      _pattern.write('.*');
      return;
    }
    _index++;
    _pattern.write('(?:.*/)?');
  }

  void _closeBrace() {
    if (_braceDepth == 0) {
      throw UnsupportedGlobException(_glob, 'unbalanced "}"');
    }
    _braceDepth--;
    _pattern.write(')');
  }

  void _literal(String char) {
    if (char == ',' && _braceDepth > 0) {
      _pattern.write('|');
      return;
    }
    if (_regExpMetacharacters.contains(char)) _pattern.write(r'\');
    _pattern.write(char);
  }

  String? get _next => _index + 1 < _glob.length ? _glob[_index + 1] : null;
}
