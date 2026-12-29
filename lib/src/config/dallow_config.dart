import 'dart:io';

import 'package:dallow/src/checks/circular_import_check.dart';
import 'package:dallow/src/checks/complexity_check.dart';
import 'package:dallow/src/checks/duplication_check.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/gate.dart';
import 'package:dallow/src/workspace/package_discovery.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Thrown when a `dallow.yaml` file cannot be read or holds a key, value or
/// glob dallow does not understand. A misread configuration is refused rather
/// than partly applied, so a typo can never produce a falsely-clean report.
class ConfigException implements Exception {
  ConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// How a rule in the `rules:` section treats the findings of one [CheckKind]:
/// report them at a fixed [severity], or drop them ([off]).
enum RuleLevel {
  error(Severity.error),
  warning(Severity.warning),
  info(Severity.info),
  off(null);

  const RuleLevel(this.severity);

  /// The severity findings are reported at, or null when the rule is off.
  final Severity? severity;
}

/// Rule levels applied only to files matched by one of the globs.
typedef RuleOverride = ({
  List<String> files,
  Map<CheckKind, RuleLevel> rules,
});

/// Allowed dependencies between named zones. Same-zone imports are implicit.
class BoundaryConfig {
  const BoundaryConfig({required this.zones, required this.rules})
    : isFeatureFirst = false;

  const BoundaryConfig.featureFirst()
    : zones = const {},
      rules = const {},
      isFeatureFirst = true;

  static const layered = BoundaryConfig(
    zones: {
      'presentation': ['lib/presentation/**'],
      'application': ['lib/application/**'],
      'domain': ['lib/domain/**'],
      'data': ['lib/data/**'],
    },
    rules: {
      'presentation': {'application'},
      'application': {'domain'},
      'data': {'domain'},
    },
  );

  final Map<String, List<String>> zones;
  final Map<String, Set<String>> rules;
  final bool isFeatureFirst;
}

/// The settings read from a package's `dallow.yaml`.
///
/// Every field is optional; [DallowConfig.defaults] is what a package without
/// a configuration file gets. A command-line flag always wins over the value
/// configured here.
class DallowConfig {
  const DallowConfig({
    this.exclude = const [],
    this.entry = const [],
    this.overrides = const [],
    this.usedAnnotations = const {},
    this.boundaries,
    this.reportGenerated = false,
    this.generatedPatterns = const [],
    this.failOn,
    this.rules = const {},
    this.ignoredDependencies = const {},
    this.maxCycleSize,
    this.minBlockSize,
    this.minLines,
    this.duplicationThreshold,
    this.duplicationExclude = const [],
    this.duplicationIncludesTests = false,
    this.maxComplexity,
    this.maxCognitive,
  });

  /// Parses the YAML [content] of a configuration file. [source] names the
  /// file in error messages.
  factory DallowConfig.parse(String content, {String source = fileName}) =>
      _ConfigParser(source).parse(content);

  /// Reads the configuration file at [path], which must exist.
  factory DallowConfig.fromFile(String path) {
    final String content;
    try {
      content = File(path).readAsStringSync();
    } on FileSystemException catch (e) {
      throw ConfigException('Could not read config file $path: ${e.message}');
    }
    return DallowConfig.parse(content, source: path);
  }

  /// Reads the configuration of the package at [packageRoot].
  ///
  /// Uses the package file, then the workspace file, then [defaults].
  factory DallowConfig.forPackage(String packageRoot, {String? fallbackRoot}) {
    final path = pathForPackage(packageRoot, fallbackRoot: fallbackRoot);
    return path == null ? defaults : DallowConfig.fromFile(path);
  }

  /// The selected file or null for built-in defaults. A recursive run
  /// supplies [fallbackRoot]. For a member analysed directly, only a
  /// declared pub or melos workspace can supply a fallback.
  static String? pathForPackage(String packageRoot, {String? fallbackRoot}) {
    final local = _configPath(packageRoot);
    if (local != null) return local;
    if (fallbackRoot != null) return _configPath(fallbackRoot);
    final root = p.normalize(p.absolute(packageRoot));
    var dir = Directory(root);
    while (dir.parent.path != dir.path) {
      if (FileSystemEntity.typeSync(p.join(dir.path, '.git')) !=
          FileSystemEntityType.notFound) {
        break;
      }
      dir = dir.parent;
      final path = _configPath(dir.path);
      if (path != null && isWorkspaceMember(dir.path, root)) return path;
    }
    return null;
  }

  static String? _configPath(String root) {
    final file = File(p.join(root, fileName));
    return file.existsSync() ? file.path : null;
  }

  /// The file dallow looks for at the root of a package.
  static const fileName = 'dallow.yaml';

  /// The configuration of a package that has no `dallow.yaml`.
  static const defaults = DallowConfig();

  /// Globs of files whose findings are never reported. The files still feed
  /// the symbol graph, so code they reference stays reachable.
  final List<String> exclude;

  /// Globs declaring files whose symbols can be called from outside Dart.
  final List<String> entry;

  /// Per-file rules, in declaration order. Later matches take precedence.
  final List<RuleOverride> overrides;

  /// Annotation names that mark declarations as externally referenced.
  final Set<String> usedAnnotations;

  /// Package-local import policy. Null leaves boundary checks disabled.
  final BoundaryConfig? boundaries;

  /// Whether findings located in generated files are reported.
  final bool reportGenerated;

  /// Globs marking files as generated, in addition to the built-in patterns
  /// and the generated-code header.
  final List<String> generatedPatterns;

  /// The lowest severity that fails the run, when the configuration sets one.
  final FailOn? failOn;

  /// Per-kind severity overrides.
  final Map<CheckKind, RuleLevel> rules;

  /// Packages the dependency check never reports.
  final Set<String> ignoredDependencies;

  final int? maxCycleSize;
  final int? minBlockSize;
  final int? minLines;
  final double? duplicationThreshold;

  /// Globs of files left out of duplicate detection only.
  final List<String> duplicationExclude;

  /// Whether duplicate detection scans test code (`test/`,
  /// `integration_test/`, `test_driver/`). Tests repeat their arrange-and-
  /// assert scaffolding by design, so they are left out unless this is set.
  final bool duplicationIncludesTests;

  final int? maxComplexity;
  final int? maxCognitive;

  /// Returns this configuration with each non-null argument replacing the
  /// configured value — how a command-line flag takes precedence.
  DallowConfig overriddenBy({
    int? maxCycleSize,
    int? minBlockSize,
    int? minLines,
    int? maxComplexity,
    int? maxCognitive,
    bool? reportGenerated,
    bool? duplicationIncludesTests,
  }) => DallowConfig(
    exclude: exclude,
    entry: entry,
    overrides: overrides,
    usedAnnotations: usedAnnotations,
    boundaries: boundaries,
    reportGenerated: reportGenerated ?? this.reportGenerated,
    generatedPatterns: generatedPatterns,
    failOn: failOn,
    rules: rules,
    ignoredDependencies: ignoredDependencies,
    maxCycleSize: maxCycleSize ?? this.maxCycleSize,
    minBlockSize: minBlockSize ?? this.minBlockSize,
    minLines: minLines ?? this.minLines,
    duplicationThreshold: duplicationThreshold,
    duplicationExclude: duplicationExclude,
    duplicationIncludesTests:
        duplicationIncludesTests ?? this.duplicationIncludesTests,
    maxComplexity: maxComplexity ?? this.maxComplexity,
    maxCognitive: maxCognitive ?? this.maxCognitive,
  );
}

abstract final class _Keys {
  static const boundaries = 'boundaries';
  static const preset = 'preset';
  static const zones = 'zones';
  static const deadCode = 'dead-code';
  static const usedAnnotations = 'used-annotations';
  static const entry = 'entry';
  static const overrides = 'overrides';
  static const files = 'files';
  static const exclude = 'exclude';
  static const generated = 'generated';
  static const report = 'report';
  static const patterns = 'patterns';
  static const failOn = 'fail-on';
  static const rules = 'rules';
  static const dependencies = 'dependencies';
  static const ignore = 'ignore';
  static const circular = 'circular';
  static const maxCycleSize = 'max-cycle-size';
  static const duplication = 'duplication';
  static const minBlockSize = 'min-block-size';
  static const minLines = 'min-lines';
  static const threshold = 'threshold';
  static const includeTests = 'include-tests';
  static const complexity = 'complexity';
  static const maxComplexity = 'max-complexity';
  static const maxCognitive = 'max-cognitive';

  static const Set<String> topLevel = {
    boundaries,
    deadCode,
    entry,
    overrides,
    exclude,
    generated,
    failOn,
    rules,
    dependencies,
    circular,
    duplication,
    complexity,
  };
}

class _ConfigParser {
  _ConfigParser(this._source);

  final String _source;

  DallowConfig parse(String content) {
    final Object? document;
    try {
      document = loadYaml(content);
    } on YamlException catch (e) {
      throw _error('is not valid YAML: ${e.message}');
    }
    if (document == null) return DallowConfig.defaults;

    final root = _section(document, 'the document');
    _rejectUnknownKeys(root, _Keys.topLevel, 'top-level');

    final generated = _subsection(root, _Keys.generated, {
      _Keys.report,
      _Keys.patterns,
    });
    final deadCode = _subsection(root, _Keys.deadCode, {_Keys.usedAnnotations});
    final dependencies = _subsection(root, _Keys.dependencies, {_Keys.ignore});
    final circular = _subsection(root, _Keys.circular, {_Keys.maxCycleSize});
    final duplication = _subsection(root, _Keys.duplication, {
      _Keys.minBlockSize,
      _Keys.minLines,
      _Keys.threshold,
      _Keys.exclude,
      _Keys.includeTests,
    });
    final complexity = _subsection(root, _Keys.complexity, {
      _Keys.maxComplexity,
      _Keys.maxCognitive,
    });

    return DallowConfig(
      exclude: _globs(root, _Keys.exclude, allowNull: true),
      entry: _globs(root, _Keys.entry),
      overrides: _overrides(root),
      usedAnnotations: _strings(deadCode, _Keys.usedAnnotations).toSet(),
      boundaries: _boundaries(root),
      reportGenerated: _bool(generated, _Keys.report) ?? false,
      generatedPatterns: _globs(generated, _Keys.patterns, allowNull: true),
      failOn: _enumValue(root, _Keys.failOn, FailOn.values),
      rules: _rules(root),
      ignoredDependencies: _strings(
        dependencies,
        _Keys.ignore,
        allowNull: true,
      ).toSet(),
      maxCycleSize: _int(circular, _Keys.maxCycleSize, min: minCycleSize),
      minBlockSize: _int(
        duplication,
        _Keys.minBlockSize,
        min: minDuplicateBlockSize,
      ),
      duplicationExclude: _globs(duplication, _Keys.exclude, allowNull: true),
      minLines: _int(duplication, _Keys.minLines, min: defaultDuplicateLines),
      duplicationThreshold: _percentage(duplication, _Keys.threshold),
      duplicationIncludesTests: _bool(duplication, _Keys.includeTests) ?? false,
      maxComplexity: _int(
        complexity,
        _Keys.maxComplexity,
        min: minComplexityThreshold,
      ),
      maxCognitive: _int(
        complexity,
        _Keys.maxCognitive,
        min: minComplexityThreshold,
      ),
    );
  }

  BoundaryConfig? _boundaries(YamlMap root) {
    if (!root.containsKey(_Keys.boundaries)) return null;
    final section = _subsection(root, _Keys.boundaries, {
      _Keys.preset,
      _Keys.zones,
      _Keys.rules,
    });
    if (section.containsKey(_Keys.preset)) {
      if (section.length != 1) {
        throw _error('Use a boundary preset or custom zones and rules.');
      }
      return switch (section[_Keys.preset]) {
        'layered' => BoundaryConfig.layered,
        'feature-first' => const BoundaryConfig.featureFirst(),
        _ => throw _error(
          "Unknown boundary preset. Use 'layered' or 'feature-first'.",
        ),
      };
    }
    final zones = _zones(_section(section[_Keys.zones], 'boundaries.zones'));
    final sources = _section(section[_Keys.rules], 'boundaries.rules');
    _rejectUnknownKeys(sources, zones.keys.toSet(), 'boundaries.rules');
    final rules = <String, Set<String>>{};
    for (final source in sources.keys.cast<String>()) {
      final targets = _strings(sources, source).toSet();
      for (final target in targets) {
        if (!zones.containsKey(target)) {
          throw _error("Unknown target zone '$target' for '$source'.");
        }
      }
      rules[source] = targets;
    }
    return BoundaryConfig(zones: zones, rules: rules);
  }

  Map<String, List<String>> _zones(YamlMap mapping) {
    if (mapping.isEmpty) throw _error('Expected at least one boundary zone.');
    final zones = <String, List<String>>{};
    for (final name in mapping.keys) {
      if (name is! String || name.trim().isEmpty) {
        throw _error('Each boundary zone needs a name.');
      }
      final files = _globs(mapping, name);
      if (files.isEmpty) throw _error("Zone '$name' needs at least one glob.");
      zones[name] = files;
    }
    return zones;
  }

  List<RuleOverride> _overrides(YamlMap root) {
    if (!root.containsKey(_Keys.overrides)) return const [];
    final entries = root[_Keys.overrides];
    if (entries is! YamlList) throw _error("'overrides' must be a list.");
    return [
      for (final (index, value) in entries.indexed)
        _override(_section(value, 'overrides[$index]'), index),
    ];
  }

  RuleOverride _override(YamlMap item, int index) {
    final where = 'overrides[$index]';
    _rejectUnknownKeys(item, {_Keys.files, _Keys.rules}, where);
    final files = _globs(item, _Keys.files);
    final rules = _rules(item);
    if (files.isEmpty || rules.isEmpty) {
      throw _error("$where needs non-empty 'files' and 'rules'.");
    }
    return (files: files, rules: rules);
  }

  Map<CheckKind, RuleLevel> _rules(YamlMap root) {
    final section = _subsection(root, _Keys.rules, {
      for (final kind in _configurableKinds) kind.id,
    });
    return {
      for (final key in section.keys.cast<String>())
        _configurableKinds.firstWhere((kind) => kind.id == key): _ruleLevel(
          section,
          key,
        ),
    };
  }

  /// `unused-ignore` findings exist only under `--report-unused-ignores`, so
  /// that flag — not a rule — is what controls them.
  static final List<CheckKind> _configurableKinds = CheckKind.values
      .where((kind) => kind != CheckKind.unusedIgnore)
      .toList(growable: false);

  /// YAML reads a bare `off` as a string but `false` as a boolean; both turn
  /// a rule off.
  RuleLevel _ruleLevel(YamlMap section, String key) {
    if (section[key] == false) return RuleLevel.off;
    return _enumValue(section, key, RuleLevel.values) ??
        (throw _error("'$key' needs a rule level."));
  }

  YamlMap _section(Object? value, String description) {
    if (value is YamlMap) return value;
    throw _error('$description must be a map of keys to values.');
  }

  YamlMap _subsection(YamlMap parent, String key, Set<String> allowed) {
    final value = parent[key];
    if (value == null) return YamlMap();
    final section = _section(value, "'$key'");
    _rejectUnknownKeys(section, allowed, "'$key'");
    return section;
  }

  void _rejectUnknownKeys(YamlMap map, Set<String> allowed, String where) {
    for (final key in map.keys) {
      if (allowed.contains(key)) continue;
      final known = allowed.toList()..sort();
      throw _error(
        "unknown $where key '$key'. Known keys: ${known.join(', ')}.",
      );
    }
  }

  // Original list settings may be present with all items commented out.
  List<String> _strings(YamlMap map, String key, {bool allowNull = false}) {
    final value = map[key];
    if (!map.containsKey(key) || (value == null && allowNull)) return const [];
    if (value is YamlList &&
        value.every((item) => item is String && item.trim().isNotEmpty)) {
      return value.cast<String>().toList(growable: false);
    }
    throw _error("'$key' must be a list of strings with non-empty values.");
  }

  List<String> _globs(YamlMap map, String key, {bool allowNull = false}) {
    final patterns = _strings(map, key, allowNull: allowNull);
    for (final pattern in patterns) {
      try {
        Glob(pattern, context: p.posix);
      } on FormatException catch (e) {
        throw _error("'$key' holds an invalid glob '$pattern': ${e.message}");
      }
    }
    return patterns;
  }

  bool? _bool(YamlMap map, String key) {
    final value = map[key];
    if (value == null || value is bool) return value as bool?;
    throw _error("'$key' must be true or false.");
  }

  double? _percentage(YamlMap map, String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is num && value >= 0 && value <= DuplicationStats.maxPercent) {
      return value.toDouble();
    }
    throw _error("'$key' must be a percentage from 0 to 100.");
  }

  int? _int(YamlMap map, String key, {required int min}) {
    final value = map[key];
    if (value == null) return null;
    if (value is! int) throw _error("'$key' must be an integer.");
    if (value < min) throw _error("'$key' must be at least $min.");
    return value;
  }

  T? _enumValue<T extends Enum>(YamlMap map, String key, List<T> values) {
    final value = map[key];
    if (value == null) return null;
    for (final candidate in values) {
      if (candidate.name == value) return candidate;
    }
    final allowed = values.map((v) => v.name).join(', ');
    throw _error("'$key' must be one of: $allowed.");
  }

  ConfigException _error(String problem) =>
      ConfigException('Invalid config $_source: $problem');
}
