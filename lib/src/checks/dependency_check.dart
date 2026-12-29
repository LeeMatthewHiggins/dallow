import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:checked_yaml/checked_yaml.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/util/dart_files.dart';
import 'package:dallow/src/util/pubspec.dart';
import 'package:path/path.dart' as p;
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:yaml/yaml.dart';

/// Packages that are legitimately depended on without ever appearing in an
/// `import`/`export` directive (build tooling, lint rule sets, asset-only
/// plugins resolved by the Flutter toolchain).
const _toolingPackages = {
  // Flutter may bundle these without a direct Dart import.
  'flutter',
  'sky_engine',
  'cupertino_icons',
  // Lint rules are enabled in analysis_options.yaml.
  'bloc_lint',
  'dart_flutter_team_lints',
  'flutter_lints',
  'lints',
  'very_good_analysis',
  // Builders and generators run via build_runner or their own executables.
  'build_config',
  'build_runner',
  'build_version',
  'build_web_compilers',
  'dependency_validator',
  'flutter_gen_runner',
  'flutter_launcher_icons',
  'flutter_native_splash',
  'freezed',
  'icons_launcher',
  'injectable_generator',
  'json_serializable',
  'retrofit_generator',
  'riverpod_generator',
};

// These development tools can run without an import. Keep checking them
// when listed as regular dependencies, for example mockito in tests.
const _devTools = {
  'auto_route_generator',
  'coverage',
  'drift_dev',
  'envied_generator',
  'ffigen',
  'go_router_builder',
  'hive_generator',
  'mockito',
};

// Pub can run build hooks when consumers install a package, without
// resolving that package's dev_dependencies.
const _runtimeDirectories = {'lib', 'bin', 'hook', 'web'};

/// Federated-plugin suffixes. A platform implementation (`<base>_web`,
/// `<base>_android`, …) or the shared interface (`<base>_platform_interface`)
/// is pulled in so the right code is bundled per platform, but is never
/// imported directly — the app imports `<base>` only. Such a dependency is
/// not "unused" when its base plugin is also a declared dependency.
const _federatedSuffixes = [
  '_platform_interface',
  '_android',
  '_ios',
  '_web',
  '_macos',
  '_windows',
  '_linux',
];

/// Captures the package name of a `package:` URI.
final _packageUri = RegExp('^package:([a-zA-Z0-9_]+)/');

/// Cross-references declared `pubspec.yaml` dependencies against the
/// `package:` imports actually present in the source tree.
class DependencyCheck {
  const DependencyCheck();

  /// Cross-checks `pubspec.yaml` against the imports under [rootPath]. A
  /// package named in [ignored] is never reported.
  List<Finding> run(String rootPath, {Set<String> ignored = const {}}) {
    final pubspecFile = File(p.join(rootPath, 'pubspec.yaml'));
    if (!pubspecFile.existsSync()) return const [];

    final Pubspec pubspec;
    try {
      pubspec = readPubspec(pubspecFile);
    } on ParsedYamlException catch (error) {
      final cause = error.innerError;
      final span = cause is YamlException ? cause.span : error.yamlNode?.span;
      return [
        Finding(
          kind: CheckKind.unparseablePubspec,
          severity: Severity.error,
          message: 'Could not parse pubspec.yaml: ${error.message}',
          file: 'pubspec.yaml',
          line: span == null ? null : span.start.line + 1,
        ),
      ];
    }
    final selfName = pubspec.name;
    final dependencies = pubspec.dependencies.keys.toSet();
    final devDependencies = pubspec.devDependencies.keys.toSet();

    final uses = _collectUses(rootPath);
    final findings = <Finding>[
      ..._unusedDependencies(dependencies, uses.anywhere),
      ..._unusedDependencies(devDependencies, uses.anywhere, dev: true),
      ..._testOnlyDependencies(dependencies, uses),
      ..._misplacedDependencies(devDependencies, uses.lib),
      ..._missingDependencies(
        uses.anywhere,
        selfName,
        dependencies,
        devDependencies,
      ),
    ];

    return findings
      ..removeWhere((f) => ignored.contains(f.symbol))
      ..sort((a, b) => (a.symbol ?? '').compareTo(b.symbol ?? ''));
  }

  _Uses _collectUses(String rootPath) {
    final uses = _Uses();
    for (final path in listDartFiles(rootPath)) {
      final relative = p.relative(path, from: rootPath);
      final underLib = isUnderLib(relative);
      final runtime = _runtimeDirectories.contains(p.split(relative).first);
      for (final name in _importedPackages(path)) {
        uses.anywhere.add(name);
        if (underLib) uses.lib.add(name);
        if (runtime) uses.runtime.add(name);
      }
    }
    return uses;
  }

  /// The packages the file at [path] imports or exports.
  ///
  /// Read from the parsed directives, so a `package:` URI inside a comment or
  /// a string literal — source text held in a test, say — is not mistaken for
  /// a real import. Include all conditional alternatives across platforms.
  Iterable<String> _importedPackages(String path) sync* {
    final unit = parseDartFile(path).unit;
    for (final directive in unit.directives.whereType<NamespaceDirective>()) {
      final uris = [
        directive.uri,
        for (final alternate in directive.configurations) alternate.uri,
      ];
      for (final uri in uris) {
        final match = _packageUri.firstMatch(uri.stringValue ?? '');
        if (match != null) yield match.group(1)!;
      }
    }
  }

  Iterable<Finding> _unusedDependencies(
    Set<String> dependencies,
    Set<String> usedAnywhere, {
    bool dev = false,
  }) sync* {
    for (final name in dependencies) {
      if (usedAnywhere.contains(name) ||
          _toolingPackages.contains(name) ||
          (dev && _devTools.contains(name)) ||
          _isFederatedImplementation(name, dependencies)) {
        continue;
      }
      yield Finding(
        kind: dev ? CheckKind.unusedDevDependency : CheckKind.unusedDependency,
        severity: Severity.warning,
        message:
            "${dev ? 'Dev dependency' : 'Dependency'} '$name' is declared "
            'but never imported.',
        file: 'pubspec.yaml',
        symbol: name,
      );
    }
  }

  Iterable<Finding> _testOnlyDependencies(
    Set<String> dependencies,
    _Uses uses,
  ) sync* {
    for (final name in dependencies) {
      if (!uses.anywhere.contains(name) ||
          uses.runtime.contains(name) ||
          _toolingPackages.contains(name) ||
          _isFederatedImplementation(name, dependencies)) {
        continue;
      }
      yield Finding(
        kind: CheckKind.testOnlyDependency,
        severity: Severity.warning,
        message:
            "Dependency '$name' is only used outside lib/, bin/, hook/ "
            'and web/. '
            'Consider moving it to dev_dependencies.',
        file: 'pubspec.yaml',
        symbol: name,
      );
    }
  }

  bool _isFederatedImplementation(String name, Set<String> dependencies) {
    for (final suffix in _federatedSuffixes) {
      if (!name.endsWith(suffix)) continue;
      final base = name.substring(0, name.length - suffix.length);
      if (base.isNotEmpty && dependencies.contains(base)) return true;
    }
    return false;
  }

  Iterable<Finding> _misplacedDependencies(
    Set<String> devDependencies,
    Set<String> usedUnderLib,
  ) sync* {
    for (final name in devDependencies) {
      if (!usedUnderLib.contains(name)) continue;
      yield Finding(
        kind: CheckKind.misplacedDependency,
        severity: Severity.warning,
        message:
            "Dev dependency '$name' is imported from lib/ and should be "
            'a regular dependency.',
        file: 'pubspec.yaml',
        symbol: name,
      );
    }
  }

  Iterable<Finding> _missingDependencies(
    Set<String> usedAnywhere,
    String selfName,
    Set<String> dependencies,
    Set<String> devDependencies,
  ) sync* {
    for (final name in usedAnywhere) {
      if (name == selfName) continue;
      if (dependencies.contains(name) || devDependencies.contains(name)) {
        continue;
      }
      yield Finding(
        kind: CheckKind.missingDependency,
        severity: Severity.error,
        message:
            "Package '$name' is imported but not declared in "
            'pubspec.yaml.',
        file: 'pubspec.yaml',
        symbol: name,
      );
    }
  }
}

class _Uses {
  final anywhere = <String>{};
  final lib = <String>{};
  final runtime = <String>{};
}
