import 'package:dallow/src/checks/boundary_check.dart';
import 'package:dallow/src/checks/circular_import_check.dart';
import 'package:dallow/src/checks/complexity_check.dart';
import 'package:dallow/src/checks/dead_code_check.dart';
import 'package:dallow/src/checks/dependency_check.dart';
import 'package:dallow/src/checks/duplication_check.dart';
import 'package:dallow/src/checks/hotspots.dart';
import 'package:dallow/src/config/dallow_config.dart';
import 'package:dallow/src/config/source_scope.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/gate/suppression.dart';
import 'package:dallow/src/graph/code_graph.dart';
import 'package:dallow/src/workspace/package_discovery.dart';
import 'package:dallow/src/workspace/sibling_references.dart';
import 'package:path/path.dart' as p;

/// Thrown when the symbol graph has holes — files or directives the analyzer
/// could not resolve — and the caller has not opted in to analysing anyway.
/// Reachability results from such a graph are confidently wrong, so refusing
/// is the safe default.
class UnresolvedSourceException implements Exception {
  UnresolvedSourceException(this.problems);

  final List<ResolutionProblem> problems;

  static const _maxListed = 5;

  String get message {
    final listed = problems.take(_maxListed).map((p) => '  $p').join('\n');
    final more = problems.length > _maxListed
        ? '\n  (+${problems.length - _maxListed} more)'
        : '';
    return 'Could not resolve ${problems.length} source location(s); '
        'dead-code and import results would be unreliable:\n$listed$more\n'
        'Run `dart pub get` (or `flutter pub get`) in the package first. '
        'To analyse anyway and report the gaps as findings, pass '
        '--allow-unresolved.';
  }

  @override
  String toString() => message;
}

/// The set of checks dallow knows how to run.
enum Check {
  deadCode,
  dependencies,
  circularImports,
  boundaries,
  duplication,
  complexity;

  /// Every check, which is what [analyze] runs unless told otherwise.
  static const Set<Check> all = {
    deadCode,
    dependencies,
    circularImports,
    boundaries,
    duplication,
    complexity,
  };

  bool get needsGraph =>
      this == Check.deadCode ||
      this == Check.circularImports ||
      this == Check.boundaries ||
      this == Check.complexity;
}

/// How inline suppression comments affect the result of an analysis.
enum IgnoreMode {
  /// Keep the original findings and score.
  raw,

  /// Record all findings but use the same score as a normal analysis.
  baseline,

  /// Apply directives in each package before combining its results.
  apply,

  /// Also report directives which matched nothing.
  reportUnused,
}

/// Runs the requested [checks] against the package rooted at [rootPath] — an
/// absolute path, or one relative to the current directory — and returns the
/// combined findings. The symbol graph is built at most once and
/// shared across the checks that need it. Pass [hotspots] to collect a
/// ranking from the complexity measurements without resolving files twice.
///
/// Suppressed findings are excluded from the report and score. Set [ignores]
/// to [IgnoreMode.raw] to measure the code without applying directives.
///
/// Settings come from [config], or from the package's `dallow.yaml` when
/// [config] is omitted. An explicit [maxCycleSize], [minBlockSize],
/// [minLines], [maxComplexity], [maxCognitive], [reportGenerated] or
/// [duplicationIncludesTests] argument overrides the configured value.
/// Pass [duplicationStats] to collect token coverage.
/// Throws [ConfigException] when the
/// configuration file is invalid.
// dallow-ignore: duplicate-code mirrored by analyzeWorkspace
Future<List<Finding>> analyze(
  String rootPath, {
  Set<Check> checks = Check.all,
  IgnoreMode ignores = IgnoreMode.apply,
  int? maxCycleSize,
  int? minBlockSize,
  int? minLines,
  DuplicationStats? duplicationStats,
  int? maxComplexity,
  int? maxCognitive,
  bool allowUnresolved = false,
  bool? reportGenerated,
  bool? duplicationIncludesTests,
  DallowConfig? config,
  Hotspots? hotspots,
}) async {
  final root = p.normalize(p.absolute(rootPath));
  final settings = (config ?? DallowConfig.forPackage(root)).overriddenBy(
    maxCycleSize: maxCycleSize,
    minBlockSize: minBlockSize,
    minLines: minLines,
    maxComplexity: maxComplexity,
    maxCognitive: maxCognitive,
    reportGenerated: reportGenerated,
    duplicationIncludesTests: duplicationIncludesTests,
  );
  final run = _AnalysisRun(
    root: root,
    checks: checks,
    settings: settings,
    hotspots: hotspots,
    allowUnresolved: allowUnresolved,
  );

  final findings = await run.execute(ignores, duplicationStats);
  return findings;
}

/// One package's analysis: the requested checks, run under resolved settings.
class _AnalysisRun {
  _AnalysisRun({
    required this.root,
    required this.checks,
    required this.settings,
    required this.hotspots,
    required this.allowUnresolved,
    this.siblings,
  }) : scope = SourceScope(root: root, config: settings);

  final String root;
  final Set<Check> checks;
  final DallowConfig settings;
  final Hotspots? hotspots;
  final bool allowUnresolved;
  final SourceScope scope;
  final SiblingReferences? siblings;

  ComplexityResult? _complexity;
  Iterable<String> _resolvedFiles = const [];

  List<Finding> finish(List<Finding> findings, IgnoreMode mode) {
    if (mode == IgnoreMode.raw) return withHealth(findings);
    final directives = const SuppressionScanner().scan(
      root,
      resolvedFiles: _resolvedFiles,
    );
    // Match raw complexity measurements too. The configured severity of
    // high-complexity affects the gate, not the weight of each function.
    final complexity = _complexity;
    if (complexity != null && !directives.isEmpty) {
      final retained = directives.apply(complexity.findings);
      final ignored = complexity.findings.toSet()..removeAll(retained);
      _complexity = ComplexityResult(
        maxComplexity: complexity.maxComplexity,
        functions: complexity.functions,
        findings: retained,
        ignoredLocations: {for (final f in ignored) (f.file!, f.line!)},
      );
    }
    final visible = directives.apply(findings);
    final scored = withHealth(visible);
    if (mode == IgnoreMode.baseline) {
      return [
        ...findings,
        ...scored.where((f) => f.kind == CheckKind.projectHealth),
      ];
    }
    return [
      ...scored,
      if (mode == IgnoreMode.reportUnused) ...directives.unusedFindings,
    ];
  }

  Future<List<Finding>> execute(
    IgnoreMode ignores,
    DuplicationStats? stats,
  ) async {
    // Check the manifest before resolving the graph. A broken package cannot
    // be scored reliably, but should not prevent analysis of its siblings.
    final dependencies = dependencyFindings();
    if (dependencies.any((f) => f.kind == CheckKind.unparseablePubspec)) {
      return _applyRules(dependencies, scope).toList();
    }
    final findings = [
      ...await graphFindings(),
      ...dependencies,
      ...duplicationFindings(stats),
    ];
    return finish(_applyRules(findings, scope).toList(), ignores);
  }

  /// Findings of the checks that need the resolved symbol graph, which is
  /// built once and only when one of them is requested.
  Future<List<Finding>> graphFindings() async {
    if (!checks.any((c) => c.needsGraph)) return const [];

    final boundaries = checks.contains(Check.boundaries)
        ? settings.boundaries
        : null;
    final graph = await CodeGraph.build(
      root,
      collectImportSites: boundaries != null,
      onExternalReference: siblings?.record,
    );
    _resolvedFiles = graph.imports.keys;
    if (graph.resolutionProblems.isNotEmpty && !allowUnresolved) {
      throw UnresolvedSourceException(graph.resolutionProblems);
    }
    return [
      ...graph.resolutionProblems.map(_unresolvedFinding),
      if (boundaries != null) ...BoundaryCheck(boundaries, scope).run(graph),
      if (checks.contains(Check.deadCode))
        ...DeadCodeCheck(
          isEntry: scope.isEntry,
          usedAnnotations: settings.usedAnnotations,
          siblings: siblings,
        ).run(graph).where(scope.reportsFinding),
      if (checks.contains(Check.circularImports))
        ...const CircularImportCheck()
            .run(graph, maxCycleSize: settings.maxCycleSize)
            .where(scope.reportsFinding),
      if (checks.contains(Check.complexity)) ..._complexityFindings(graph),
    ];
  }

  List<Finding> _complexityFindings(CodeGraph graph) {
    final result = const ComplexityCheck().run(
      graph,
      maxComplexity: settings.maxComplexity,
      maxCognitive: settings.maxCognitive,
      include: scope.reports,
    );
    hotspots?.add(root, result.functions);
    _complexity = result;
    return result.findings;
  }

  List<Finding> dependencyFindings() => checks.contains(Check.dependencies)
      ? const DependencyCheck().run(root, ignored: settings.ignoredDependencies)
      : const [];

  List<Finding> duplicationFindings(DuplicationStats? stats) => [
    if (checks.contains(Check.duplication))
      ...const DuplicationCheck().run(
        root,
        minBlockSize: settings.minBlockSize,
        minLines: settings.minLines,
        stats: stats,
        include: scope.scansForDuplication,
      ),
  ];

  /// Appends the project health finding, scored from [findings], when the
  /// complexity check ran.
  List<Finding> withHealth(List<Finding> findings) {
    final complexity = _complexity;
    if (complexity == null) return findings;

    final health = complexity.healthFinding(
      measuredDuplication: checks.contains(Check.duplication),
      measuredDeadCode: checks.contains(Check.deadCode),
      otherFindings: findings.where(
        (f) => !_excludedFromHealth.contains(f.kind),
      ),
    );
    return [
      ...findings,
      ..._applyRules([health], scope),
    ];
  }

  static const Set<CheckKind> _excludedFromHealth = {
    CheckKind.highComplexity,
    CheckKind.projectHealth,
    CheckKind.unresolvedSource,
  };
}

/// Applies package and per-file rules. A finding whose kind is switched
/// off is dropped, one with a severity override is reported at that severity,
/// and every other finding passes through unchanged.
Iterable<Finding> _applyRules(
  Iterable<Finding> findings,
  SourceScope scope,
) sync* {
  for (final finding in findings) {
    final level = scope.levelFor(finding);
    if (level == null) {
      yield finding;
      continue;
    }
    final severity = level.severity;
    if (severity != null) yield finding.withSeverity(severity);
  }
}

Finding _unresolvedFinding(ResolutionProblem problem) => Finding(
  kind: CheckKind.unresolvedSource,
  severity: Severity.warning,
  message:
      'Unresolved source (${problem.message}); dead-code and '
      'circular-import findings that depend on it may be wrong.',
  file: problem.relativePath,
  line: problem.line,
);

/// Runs [analyze] against every member package discovered under [root] and
/// returns the aggregated findings, each tagged (via [Finding.withPackage])
/// with its package's path relative to [root] so results stay attributable.
///
/// Member packages are found with [discoverWorkspace] (melos globs, then a pub
/// `workspace:` list, then nested `pubspec.yaml` files). Packages are analysed
/// in sorted-path order and their findings concatenated, so a single
/// `exitCodeFor` call over the result honours `--fail-on` across every package.
///
/// Pass [discovery] to reuse a [WorkspaceDiscovery] already computed by the
/// caller (e.g. for an empty-workspace guard), so the filesystem walk runs once
/// per recursive run rather than twice. When omitted, discovery runs here.
///
/// Each package is analysed with [config] when given; otherwise with its own
/// `dallow.yaml`, falling back to the one at the workspace [root].
/// Resolved references from sibling packages seed dead-code reachability,
/// including references made from another member's tests.
Future<List<Finding>> analyzeWorkspace(
  String root, {
  Set<Check> checks = Check.all,
  IgnoreMode ignores = IgnoreMode.apply,
  int? maxCycleSize,
  int? minBlockSize,
  int? minLines,
  DuplicationStats? duplicationStats,
  int? maxComplexity,
  int? maxCognitive,
  bool allowUnresolved = false,
  bool? reportGenerated,
  bool? duplicationIncludesTests,
  DallowConfig? config,
  WorkspaceDiscovery? discovery,
  Hotspots? hotspots,
}) async {
  final normalisedRoot = p.normalize(p.absolute(root));
  final resolved = discovery ?? discoverWorkspace(normalisedRoot);

  final siblings =
      checks.contains(Check.deadCode) && resolved.packageRoots.length > 1
      ? SiblingReferences(normalisedRoot)
      : null;

  Future<List<Finding>> analyzeMember(
    String packageRoot, {
    bool revisit = false,
  }) {
    final base =
        config ??
        DallowConfig.forPackage(packageRoot, fallbackRoot: normalisedRoot);
    return _AnalysisRun(
      root: packageRoot,
      checks: checks,
      allowUnresolved: allowUnresolved,
      siblings: siblings,
      hotspots: revisit ? null : hotspots,
      settings: base.overriddenBy(
        maxCycleSize: maxCycleSize,
        minBlockSize: minBlockSize,
        minLines: minLines,
        maxComplexity: maxComplexity,
        maxCognitive: maxCognitive,
        reportGenerated: reportGenerated,
        duplicationIncludesTests: duplicationIncludesTests,
      ),
    ).execute(ignores, revisit ? null : duplicationStats);
  }

  // The first pass sees every outgoing reference regardless of reachability.
  // Revisit only earlier packages with a newly referenced declaration, so
  // transitive uses, file grouping and health scores are recomputed together.
  final results = {
    for (final dir in resolved.packageRoots) dir: await analyzeMember(dir),
  };
  final aggregated = <Finding>[];
  for (final packageRoot in resolved.packageRoots) {
    final findings = siblings?.revisit.contains(packageRoot) ?? false
        ? await analyzeMember(packageRoot, revisit: true)
        : results[packageRoot]!;
    final relative = p.relative(packageRoot, from: normalisedRoot);
    final label = relative == '.' ? '.' : p.split(relative).join('/');
    for (final finding in findings) {
      aggregated.add(finding.withPackage(label));
    }
  }
  return aggregated;
}
