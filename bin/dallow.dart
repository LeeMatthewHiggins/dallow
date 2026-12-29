import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final runner =
      CommandRunner<int>(
          'dallow',
          'Check Dart and Flutter packages and measure project health.',
        )
        ..addCommand(_AnalyzeCommand())
        ..addCommand(_InitCommand())
        ..addCommand(_ConfigCommand())
        ..addCommand(_FixCommand())
        ..addCommand(_DeadCodeCommand())
        ..addCommand(_DepsCommand())
        ..addCommand(_CircularCommand())
        ..addCommand(_BoundariesCommand())
        ..addCommand(_DuplicationCommand())
        ..addCommand(_ComplexityCommand());
  runner.argParser.addFlag(
    'version',
    negatable: false,
    help: 'Print the dallow version and the analyzer version it runs on.',
  );

  try {
    final topLevel = runner.parse(args);
    if (topLevel['version'] as bool) {
      stdout.writeln(
        'dallow $dallowVersion (analyzer ${await analyzerVersion()})',
      );
      exit(0);
    }
    final code = await runner.runCommand(topLevel) ?? 0;
    exit(code);
  } on UsageException catch (e) {
    stderr.writeln(e);
    exit(_ExitCode.usage);
  }
}

abstract final class _ExitCode {
  static const success = 0;
  static const gateFailed = 1;
  static const usage = 64;
  static const sdkNotFound = 69;
  static const internalError = 70;
  static const unresolvedSource = 78;
}

/// A problem with how the command was invoked.
class _UsageError implements Exception {
  _UsageError(this.message);

  final String message;
}

/// The settings given as command-line flags. A null field means the flag was
/// absent and the configured value applies.
class _Overrides {
  const _Overrides({
    required this.maxCycleSize,
    required this.minBlockSize,
    required this.minLines,
    required this.maxComplexity,
    required this.maxCognitive,
    required this.reportGenerated,
    required this.duplicationIncludesTests,
  });

  final int? maxCycleSize;
  final int? minBlockSize;
  final int? minLines;
  final int? maxComplexity;
  final int? maxCognitive;
  final bool? reportGenerated;
  final bool? duplicationIncludesTests;

  DallowConfig apply(DallowConfig config) => config.overriddenBy(
    maxCycleSize: maxCycleSize,
    minBlockSize: minBlockSize,
    minLines: minLines,
    maxComplexity: maxComplexity,
    maxCognitive: maxCognitive,
    reportGenerated: reportGenerated,
    duplicationIncludesTests: duplicationIncludesTests,
  );
}

/// Parse and resolve settings the same way for inspection and analysis.
abstract class _ConfiguredCommand extends Command<int> {
  _ConfiguredCommand() {
    argParser
      ..addOption(
        'fail-on',
        allowed: ['error', 'warning', 'info', 'never'],
        help:
            'Exit 1 at or above this severity. Defaults to the configured '
            'threshold or error.',
      )
      ..addOption(
        'config',
        abbr: 'c',
        valueHelp: 'file',
        help: 'Override ${DallowConfig.fileName} for every package.',
      )
      ..addFlag(
        'include-generated',
        negatable: false,
        help: 'Include generated code in findings and scores.',
      )
      ..addOption(
        'max-cycle-size',
        valueHelp: 'files',
        help: 'Skip import cycles larger than this number of files.',
      )
      ..addFlag(
        'include-tests',
        negatable: false,
        help: 'Include test directories in duplicate detection.',
      )
      ..addOption(
        'min-block-size',
        valueHelp: 'tokens',
        help:
            'Minimum repeated block size in tokens '
            '(default $defaultDuplicateBlockSize).',
      )
      ..addOption(
        'min-lines',
        valueHelp: 'lines',
        help: 'Minimum line span of each repeated block (default 1).',
      )
      ..addOption(
        'threshold',
        valueHelp: 'percent',
        help:
            'Exit 1 if duplication exceeds this percentage (0–100), '
            'even with --fail-on never.',
      )
      ..addOption(
        'max-complexity',
        valueHelp: 'limit',
        help:
            'Report functions above this cyclomatic complexity '
            '(default $defaultMaxComplexity).',
      )
      ..addOption(
        'max-cognitive',
        valueHelp: 'limit',
        help:
            'Report functions above this cognitive complexity '
            '(default $defaultMaxCognitive).',
      )
      ..addMultiOption(
        'workspace',
        valueHelp: 'name-or-glob',
        splitCommas: false,
        help:
            'Select workspace packages by name or path. Repeat to combine '
            'patterns or prefix with ! to exclude. Implies --recursive.',
      )
      ..addOption(
        'changed-workspaces',
        valueHelp: 'ref',
        help: 'Check members changed in <ref>...HEAD. Implies --recursive.',
      )
      ..addFlag(
        'recursive',
        abbr: 'r',
        negatable: false,
        help:
            'Check each package in a melos workspace, pub workspace or '
            'nested package tree.',
      );
  }

  @override
  String get invocation => 'dallow $name [path] [options]';

  bool get _supportsThreshold => true;

  bool get _recursive =>
      (argResults!['recursive'] as bool) ||
      argResults!.wasParsed('workspace') ||
      argResults!.wasParsed('changed-workspaces');

  Future<int> _run(String root);

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    final root = p.normalize(p.absolute(rest.isEmpty ? '.' : rest.first));
    try {
      if (rest.length > 1) throw _UsageError('Expected one package path.');
      if (!Directory(root).existsSync()) {
        throw _UsageError('No such directory: $root');
      }
      return await _run(root);
    } on Object catch (error) {
      return switch (error) {
        _UsageError(:final message) => _fail(message, _ExitCode.usage),
        ConfigException() ||
        GateException() ||
        UnsupportedGlobException() => _fail('$error', _ExitCode.usage),
        SdkNotFoundException() => _fail('$error', _ExitCode.sdkNotFound),
        UnresolvedSourceException() => _fail(
          '$error',
          _ExitCode.unresolvedSource,
        ),
        _ => _internalError(root, error),
      };
    }
  }

  // Analyzer failures can be Errors as well as Exceptions. Keep the full
  // diagnostic on one line and never emit a misleading empty report.
  int _internalError(String root, Object error) {
    final message = 'Analysis failed for $root: $error'.replaceAll(
      RegExp(r'[\r\n]+'),
      ' ',
    );
    if (argParser.options.containsKey('format') &&
        argResults!['format'] == 'json') {
      stdout.writeln(
        jsonEncode({
          'error': {
            'code': _ExitCode.internalError,
            'path': root,
            'message': message,
          },
        }),
      );
    }
    return _fail(message, _ExitCode.internalError);
  }

  int _fail(String message, int exitCode) {
    stderr.writeln(message);
    return exitCode;
  }

  double? _duplicationThreshold(DallowConfig config) {
    final raw = argResults!['threshold'] as String?;
    if (raw == null) return config.duplicationThreshold;
    if (!_supportsThreshold) {
      throw _UsageError('Use --threshold with analyze or duplication.');
    }
    final limit = double.tryParse(raw);
    if (limit != null && limit >= 0 && limit <= DuplicationStats.maxPercent) {
      return limit;
    }
    throw _UsageError('--threshold must be a percentage from 0 to 100.');
  }

  /// The settings given as flags, each null when its flag is absent so the
  /// configured value applies.
  _Overrides _overrides() => _Overrides(
    maxCycleSize: _threshold(
      'max-cycle-size',
      minimum: minCycleSize,
      belowMinimum:
          'the smallest possible cycle; a lower value would '
          'skip every cycle and disable the check',
    ),
    minBlockSize: _threshold(
      'min-block-size',
      minimum: minDuplicateBlockSize,
      belowMinimum: 'smaller matches are too noisy to gate reliably',
    ),
    minLines: _threshold('min-lines', minimum: defaultDuplicateLines),
    maxComplexity: _threshold(
      'max-complexity',
      minimum: minComplexityThreshold,
    ),
    maxCognitive: _threshold('max-cognitive', minimum: minComplexityThreshold),
    reportGenerated: _enabledOrNull('include-generated'),
    duplicationIncludesTests: _enabledOrNull('include-tests'),
  );

  /// The integer given for [option], or null when the option is absent.
  int? _threshold(
    String option, {
    required int minimum,
    String? belowMinimum,
  }) {
    final raw = argResults![option] as String?;
    if (raw == null) return null;
    final value = int.tryParse(raw);
    if (value == null) {
      throw _UsageError('--$option must be an integer: $raw');
    }
    if (value < minimum) {
      final reason = belowMinimum == null ? '' : ' ($belowMinimum)';
      throw _UsageError('--$option must be at least $minimum$reason.');
    }
    return value;
  }

  /// True when the on/off [flag] was passed, else null so the configured
  /// value applies.
  bool? _enabledOrNull(String flag) =>
      (argResults![flag] as bool) ? true : null;

  /// The gate threshold: the `--fail-on` flag, else the configured value,
  /// else `error`.
  FailOn _failOn(DallowConfig config) {
    final flag = argResults!['fail-on'] as String?;
    if (flag != null) return FailOn.values.byName(flag);
    return config.failOn ?? FailOn.error;
  }

  String? get _explicitPath {
    final path = argResults!['config'] as String?;
    return path == null ? null : p.normalize(p.absolute(path));
  }

  String? _configPath(String root, {String? fallbackRoot}) =>
      _explicitPath ??
      DallowConfig.pathForPackage(root, fallbackRoot: fallbackRoot);

  DallowConfig _readConfig(String? path) =>
      path == null ? DallowConfig.defaults : DallowConfig.fromFile(path);

  Future<WorkspaceDiscovery> _discover(String root) async {
    final discovery = discoverWorkspace(root);
    if (discovery.packageRoots.isEmpty) {
      throw _UsageError(
        'No packages found under $root. Looked for melos.yaml packages, a '
        'pub workspace (pubspec.yaml with a workspace: list), then any '
        'nested pubspec.yaml.',
      );
    }
    final ref = argResults!['changed-workspaces'] as String?;
    final selected = selectWorkspace(
      root,
      discovery,
      patterns: argResults!['workspace'] as List<String>,
      changedFiles: ref == null
          ? null
          : await changedFilesSince(
              ref,
              packageRoot: root,
              includeDeleted: true,
            ),
    );
    if (selected.packageRoots.isEmpty) {
      stderr.writeln('No changed packages since $ref.');
    }
    return selected;
  }
}

abstract class _CheckCommand extends _ConfiguredCommand {
  _CheckCommand() {
    argParser
      ..addOption(
        'format',
        abbr: 'f',
        allowed: ReportFormat.values.map((format) => format.flag),
        defaultsTo: 'console',
        help: 'Choose a report format. Use SARIF 2.1.0 for code scanning.',
      )
      ..addOption(
        'changed-since',
        valueHelp: 'ref',
        help:
            'Keep files changed in <ref>...HEAD, plus package-wide and '
            'pubspec.yaml findings.',
      )
      ..addOption(
        'baseline',
        valueHelp: 'file',
        help: 'Hide findings recorded in this JSON baseline.',
      )
      ..addOption(
        'write-baseline',
        valueHelp: 'file',
        help: 'Save all current findings as a JSON baseline and exit 0.',
      )
      ..addFlag(
        'report-unused-ignores',
        negatable: false,
        help: 'Report dallow-ignore comments that suppressed nothing.',
      )
      ..addFlag(
        'allow-unresolved',
        negatable: false,
        help:
            'Continue with warnings for unresolved source. Dead code and '
            'cycle results may be unreliable.',
      );
  }

  Set<Check> get checks;

  @override
  bool get _supportsThreshold => checks.contains(Check.duplication);

  /// Only a full analysis produces a score suitable for a project badge.
  File? get badge => null;

  Future<Hotspots?> _hotspots(String root, ReportFormat format) async => null;

  @override
  Future<int> _run(String root) async {
    final badgeFile = badge;
    final format = ReportFormat.values.firstWhere(
      (f) => f.flag == argResults!['format'],
    );
    final hotspots = await _hotspots(root, format);
    final explicitConfig = _explicitPath == null
        ? null
        : _readConfig(_explicitPath);
    final rootConfig = explicitConfig ?? DallowConfig.forPackage(root);
    final overrides = _overrides();
    _validateBoundaries(rootConfig);
    final limit = _duplicationThreshold(rootConfig);
    final duplication = checks.contains(Check.duplication)
        ? DuplicationStats()
        : null;

    final result = _recursive
        ? await _analyzeWorkspace(
            root,
            explicitConfig,
            overrides,
            hotspots,
            duplication,
          )
        : await analyze(
            root,
            checks: checks,
            ignores: _ignores,
            hotspots: hotspots,
            allowUnresolved: _allowUnresolved,
            duplicationStats: duplication,
            config: overrides.apply(rootConfig),
          );

    // --write-baseline short-circuits the gate: capture all current findings
    // and exit 0, regardless of --changed-since / --baseline.
    final writeBaseline = argResults!['write-baseline'] as String?;
    if (writeBaseline != null) return _writeBaseline(writeBaseline, result);

    final findings = result ?? const <Finding>[];
    final measured = result == null ? null : duplication;
    final gated = await _applyGate(findings, root);
    // Validate gate inputs before writing, but keep the whole-package score
    // even when a baseline hides the project-health finding.
    if (badgeFile != null &&
        !findings.any((f) => f.kind == CheckKind.unparseablePubspec)) {
      _writeBadge(badgeFile, findings);
    }
    stdout.writeln(
      Reporter(
        format,
        hotspots: hotspots?.ranked,
        duplication: measured,
      ).render(gated),
    );
    return _gateResult(gated, rootConfig, measured, limit);
  }

  void _validateBoundaries(DallowConfig rootConfig) {
    if (this is _BoundariesCommand &&
        !_recursive &&
        rootConfig.boundaries == null) {
      throw _UsageError('Configure boundaries in dallow.yaml first.');
    }
  }

  int _gateResult(
    List<Finding> gated,
    DallowConfig rootConfig,
    DuplicationStats? duplication,
    double? limit,
  ) {
    if (duplication != null && limit != null && duplication.percent > limit) {
      return _fail(
        'Duplication (${duplication.percent}%) exceeds the $limit% threshold.',
        _ExitCode.gateFailed,
      );
    }
    return exitCodeFor(gated, failOn: _failOn(rootConfig));
  }

  void _writeBadge(File file, List<Finding> findings) {
    final health = findings.map((f) => f.health).nonNulls.singleOrNull;
    if (health == null) {
      throw _UsageError(
        'Enable the project-health rule in your configuration to use --badge.',
      );
    }
    try {
      final parent = file.parent..createSync(recursive: true);
      // Replace the previous badge only after the new SVG is complete.
      final temp = parent.createTempSync('.dallow-');
      try {
        File(p.join(temp.path, 'badge.svg'))
          ..writeAsStringSync(renderHealthBadge(health))
          ..renameSync(file.path);
      } finally {
        temp.deleteSync(recursive: true);
      }
    } on FileSystemException catch (e) {
      final reason = e.osError?.message ?? e.message;
      throw _UsageError('Cannot write --badge to ${file.path}: $reason');
    }
  }

  IgnoreMode get _ignores {
    if (argResults!['write-baseline'] != null) return IgnoreMode.baseline;
    return argResults!['report-unused-ignores'] as bool
        ? IgnoreMode.reportUnused
        : IgnoreMode.apply;
  }

  bool get _allowUnresolved => argResults!['allow-unresolved'] as bool;

  /// Return null when no member changed so an empty run cannot replace a
  /// baseline. Scanning a clean package still produces an empty list.
  Future<List<Finding>?> _analyzeWorkspace(
    String root,
    DallowConfig? explicitConfig,
    _Overrides overrides,
    Hotspots? hotspots,
    DuplicationStats? duplication,
  ) async {
    final discovery = await _discover(root);
    // Informational, on stderr so stdout stays clean for json/markdown.
    if (discovery.packageRoots.isEmpty) return null;
    stderr.writeln(
      'Scanning ${discovery.packageRoots.length} packages '
      '(${discovery.strategy.name}).',
    );
    final findings = await analyzeWorkspace(
      root,
      ignores: _ignores,
      checks: checks,
      maxCycleSize: overrides.maxCycleSize,
      minBlockSize: overrides.minBlockSize,
      minLines: overrides.minLines,
      duplicationStats: duplication,
      maxComplexity: overrides.maxComplexity,
      maxCognitive: overrides.maxCognitive,
      allowUnresolved: _allowUnresolved,
      reportGenerated: overrides.reportGenerated,
      duplicationIncludesTests: overrides.duplicationIncludesTests,
      config: explicitConfig,
      discovery: discovery,
      hotspots: hotspots,
    );
    return findings;
  }

  int _writeBaseline(String path, List<Finding>? findings) {
    // An empty workspace selection must leave any existing baseline intact.
    if (findings == null) return _ExitCode.success;
    File(path).writeAsStringSync(encodeBaseline(findings));
    stderr.writeln(
      'Wrote baseline with ${findings.length} finding(s) to $path',
    );
    return _ExitCode.success;
  }

  /// Inline directives are already applied in each package's own namespace.
  Future<List<Finding>> _applyGate(List<Finding> findings, String root) async {
    final filters = <FindingFilter>[];

    final changedSince = argResults!['changed-since'] as String?;
    if (changedSince != null) {
      final changed = await changedFilesSince(changedSince, packageRoot: root);
      filters.add(changedSinceFilter(changed));
    }

    final baselinePath = argResults!['baseline'] as String?;
    if (baselinePath != null) {
      final file = File(baselinePath);
      if (!file.existsSync()) {
        throw GateException('No such baseline file: $baselinePath');
      }
      filters.add(baselineFilter(Baseline.parse(file.readAsStringSync())));
    }

    if (_ignores != IgnoreMode.reportUnused) {
      return applyFilters(findings, filters);
    }
    return [
      ...applyFilters(
        findings.where((f) => f.kind != CheckKind.unusedIgnore).toList(),
        filters,
      ),
      ...findings.where((f) => f.kind == CheckKind.unusedIgnore),
    ];
  }
}

class _InitCommand extends Command<int> {
  @override
  String get name => 'init';

  @override
  String get description => 'Create a commented ${DallowConfig.fileName}.';

  @override
  String get invocation => 'dallow init [path]';

  @override
  int run() {
    final paths = argResults!.rest;
    if (paths.length > 1) usageException('Expected one package path.');
    final file = File(p.join(paths.firstOrNull ?? '.', DallowConfig.fileName));
    try {
      file
        ..createSync(exclusive: true)
        ..writeAsStringSync(
          _configurationYaml(
            DallowConfig.defaults,
            failOn: FailOn.error,
            threshold: null,
          ),
        );
      stdout.writeln('Created ${file.path}');
      return _ExitCode.success;
    } on FileSystemException catch (e) {
      final reason = file.existsSync() ? 'already exists' : e.message;
      stderr.writeln('Cannot create ${file.path}: $reason.');
      return _ExitCode.usage;
    }
  }
}

class _ConfigCommand extends _ConfiguredCommand {
  @override
  String get name => 'config';

  @override
  String get description =>
      'Print the effective YAML settings and their source without analysing.';

  @override
  Future<int> _run(String root) async {
    final rootPath = _configPath(root);
    final gate = _readConfig(rootPath);
    final overrides = _overrides();
    final failOn = _failOn(gate);
    final threshold = _duplicationThreshold(gate);
    final recursive = _recursive;
    final packages = recursive ? (await _discover(root)).packageRoots : [root];
    final flags = _flags;
    final documents = <String>[];
    for (final package in packages) {
      final path = recursive
          ? _configPath(package, fallbackRoot: root)
          : rootPath;
      final config = path == rootPath ? gate : _readConfig(path);
      final output = StringBuffer()
        ..writeln('# Package: ${_source(p.relative(package, from: root))}')
        ..writeln('# Source: ${_source(path)}');
      if (recursive && path != rootPath) {
        output.writeln(
          '# Workspace fail-on and threshold: ${_source(rootPath)}',
        );
      }
      if (flags.isNotEmpty) output.writeln('# Overrides: $flags');
      output.write(
        _configurationYaml(
          overrides.apply(config),
          failOn: failOn,
          threshold: threshold,
        ),
      );
      documents.add(output.toString());
    }
    stdout.write(documents.join('---\n'));
    return _ExitCode.success;
  }

  String _source(String? path) =>
      path?.replaceAll(RegExp(r'[\r\n]'), ' ') ?? 'built-in defaults';

  String get _flags => argResults!.options
      .where(argResults!.wasParsed)
      .where((key) => key != 'config' && key != 'recursive')
      .map((key) => '--$key')
      .join(', ');
}

/// Use a single, round-trippable representation for the starter and the
/// resolved settings. JSON string lists are also valid YAML flow sequences.
String _configurationYaml(
  DallowConfig config, {
  required FailOn failOn,
  required double? threshold,
}) {
  final rules = {
    for (final rule in config.rules.entries) rule.key.id: rule.value.name,
  };
  return '''
# Choose the lowest severity that fails a run (error, warning, info or never).
fail-on: ${failOn.name}
# Set individual rules to error, warning, info or off.
rules: ${jsonEncode(rules)}
# Hide findings in matching paths, for example ["lib/legacy/**"].
exclude: ${jsonEncode(config.exclude)}
${_extraConfigurationYaml(config)}
generated:
  report: ${config.reportGenerated}
  patterns: ${jsonEncode(config.generatedPatterns)}
dependencies:
  ignore: ${jsonEncode(config.ignoredDependencies.toList())}
circular:
  max-cycle-size: ${config.maxCycleSize}  # null includes every cycle
duplication:
  min-block-size: ${config.minBlockSize ?? defaultDuplicateBlockSize}  # tokens
  min-lines: ${config.minLines ?? defaultDuplicateLines}
  threshold: $threshold  # percentage from 0 to 100, or null for no limit
  include-tests: ${config.duplicationIncludesTests}
  exclude: ${jsonEncode(config.duplicationExclude)}
complexity:
  max-complexity: ${config.maxComplexity ?? defaultMaxComplexity}
  max-cognitive: ${config.maxCognitive ?? defaultMaxCognitive}
''';
}

String _extraConfigurationYaml(DallowConfig config) {
  final lines = [
    'entry: ${jsonEncode(config.entry)}',
    'dead-code:',
    '  used-annotations: ${jsonEncode(config.usedAnnotations.toList())}',
    if (config.overrides.isEmpty) 'overrides: []' else 'overrides:',
  ];
  for (final item in config.overrides) {
    final levels = {
      for (final rule in item.rules.entries) rule.key.id: rule.value.name,
    };
    lines
      ..add('  - files: ${jsonEncode(item.files)}')
      ..add('    rules: ${jsonEncode(levels)}');
  }

  // An absent section disables boundaries. A null value is invalid.
  final policy = config.boundaries;
  if (policy != null) {
    lines.add('boundaries:');
    if (policy.isFeatureFirst) {
      lines.add('  preset: feature-first');
    } else if (identical(policy, BoundaryConfig.layered)) {
      lines.add('  preset: layered');
    } else {
      final targets = {
        for (final rule in policy.rules.entries) rule.key: rule.value.toList(),
      };
      lines
        ..add('  zones: ${jsonEncode(policy.zones)}')
        ..add('  rules: ${jsonEncode(targets)}');
    }
  }
  return lines.join('\n');
}

class _FixCommand extends Command<int> {
  _FixCommand() {
    argParser.addFlag(
      'dry-run',
      negatable: false,
      help: 'Print a diff without writing files.',
    );
  }

  @override
  String get name => 'fix';

  @override
  String get description =>
      'Remove unused dependencies and private declarations where safe.';

  @override
  String get invocation => 'dallow fix [path] [--dry-run]';

  @override
  Future<int> run() async {
    final paths = argResults!.rest;
    if (paths.length > 1) usageException('Expected one package path.');
    try {
      final plan = await planFixes(paths.firstOrNull ?? '.');
      if (plan.isEmpty) {
        stdout.writeln('Nothing to fix.');
      } else if (argResults!['dry-run'] as bool) {
        stdout.write(plan.diff);
      } else if (plan.apply()) {
        stdout.writeln(
          'Applied fixes. Review the changes and run dart analyze.',
        );
      } else {
        stderr.writeln('Files changed during analysis. Run dallow fix again.');
        return _ExitCode.gateFailed;
      }
      return _ExitCode.success;
    } on ConfigException catch (e) {
      stderr.writeln(e.message);
    } on FormatException catch (e) {
      stderr.writeln(e.message);
    } on FileSystemException catch (e) {
      stderr.writeln(e);
    } on SdkNotFoundException catch (e) {
      stderr.writeln(e.message);
      return _ExitCode.sdkNotFound;
    }
    return _ExitCode.usage;
  }
}

class _AnalyzeCommand extends _CheckCommand {
  _AnalyzeCommand() {
    argParser.addOption(
      'badge',
      valueHelp: 'file.svg',
      help:
          'Write the full package health score and grade as an SVG badge. '
          'Use with a single package, without --write-baseline.',
    );
  }

  @override
  File? get badge {
    final path = argResults!['badge'] as String?;
    if (path == null) return null;
    if (_recursive) {
      throw _UsageError(
        '--badge needs one package. Pass its path without --recursive.',
      );
    }
    if (argResults!['write-baseline'] != null) {
      throw _UsageError('Run --badge and --write-baseline separately.');
    }
    if (p.extension(path).toLowerCase() != '.svg') {
      throw _UsageError('--badge requires a file ending in .svg.');
    }
    return File(path);
  }

  @override
  String get name => 'analyze';

  @override
  String get description =>
      'Run every check and optionally write a score badge.';

  @override
  Set<Check> get checks => Check.values.toSet();
}

class _DeadCodeCommand extends _CheckCommand {
  @override
  String get name => 'dead-code';

  @override
  String get description => 'Find symbols unreachable from any entrypoint.';

  @override
  Set<Check> get checks => {Check.deadCode};
}

class _DepsCommand extends _CheckCommand {
  @override
  String get name => 'deps';

  @override
  String get description => 'Check dependency hygiene against pubspec.yaml.';

  @override
  Set<Check> get checks => {Check.dependencies};
}

class _CircularCommand extends _CheckCommand {
  @override
  String get name => 'circular';

  @override
  String get description => 'Detect circular imports between files.';

  @override
  Set<Check> get checks => {Check.circularImports};
}

class _BoundariesCommand extends _CheckCommand {
  @override
  String get name => 'boundaries';

  @override
  String get description => 'Check import and export rules from dallow.yaml.';

  @override
  Set<Check> get checks => {Check.boundaries};
}

class _DuplicationCommand extends _CheckCommand {
  @override
  String get name => 'duplication';

  @override
  String get description => 'Detect duplicated Dart token blocks.';

  @override
  Set<Check> get checks => {Check.duplication};
}

class _ComplexityCommand extends _CheckCommand {
  _ComplexityCommand() {
    argParser
      ..addFlag(
        'hotspots',
        negatable: false,
        help: 'Rank files by commit count times summed cyclomatic complexity.',
      )
      ..addOption(
        'since',
        valueHelp: 'date',
        defaultsTo: Hotspots.defaultSince,
        help: 'Git date marking the beginning of the hotspot window.',
      )
      ..addOption(
        'min-commits',
        valueHelp: 'count',
        help: 'Minimum commits (default ${Hotspots.defaultMinCommits}).',
      )
      ..addOption(
        'top',
        valueHelp: 'count',
        help: 'Maximum hotspots to show (default ${Hotspots.defaultLimit}).',
      );
  }

  @override
  Future<Hotspots?> _hotspots(String root, ReportFormat format) async {
    if (!(argResults!['hotspots'] as bool)) {
      if (['since', 'min-commits', 'top'].any(argResults!.wasParsed)) {
        throw _UsageError('--since, --min-commits and --top need --hotspots.');
      }
      return null;
    }
    if (!format.supportsHotspots || argResults!.wasParsed('write-baseline')) {
      throw _UsageError(
        'Use --hotspots with console, json or markdown and without '
        '--write-baseline.',
      );
    }
    final hotspots = await Hotspots.fromGit(
      root,
      since: argResults!['since'] as String,
      minCommits:
          _threshold('min-commits', minimum: 1) ?? Hotspots.defaultMinCommits,
      limit: _threshold('top', minimum: 1) ?? Hotspots.defaultLimit,
    );
    return hotspots;
  }

  @override
  String get name => 'complexity';

  @override
  String get description =>
      'Measure cyclomatic and cognitive complexity and project health.';

  @override
  Set<Check> get checks => {Check.complexity};
}
