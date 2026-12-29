import 'dart:math' as math;

import 'package:dallow/src/finding.dart';
import 'package:dallow/src/graph/code_graph.dart';

/// The smallest useful cyclomatic complexity threshold.
const minComplexityThreshold = 1;

/// Default maximum cyclomatic complexity before a function is reported.
const defaultMaxComplexity = 10;

/// Default maximum cognitive complexity before a function is reported.
const defaultMaxCognitive = 15;

/// Reports bodies exceeding either complexity limit and scores the package.
class ComplexityCheck {
  const ComplexityCheck();

  /// Measures every function in [graph]. A function is left out — of the
  /// findings and of the health score — when [include], given the
  /// package-relative path of its file, returns false.
  ComplexityResult run(
    CodeGraph graph, {
    int? maxComplexity,
    int? maxCognitive,
    bool Function(String relativePath)? include,
  }) {
    final threshold = maxComplexity ?? defaultMaxComplexity;
    final cognitiveLimit = maxCognitive ?? defaultMaxCognitive;
    final functions =
        graph.functions
            .where((f) => include == null || include(f.relativePath))
            .toList(growable: false)
          ..sort((a, b) {
            final byFile = a.relativePath.compareTo(b.relativePath);
            if (byFile != 0) return byFile;
            return a.line.compareTo(b.line);
          });

    final findings = <Finding>[];
    for (final function in functions) {
      final cyclomatic = function.complexity;
      final cognitive = function.cognitiveComplexity;
      final exceeded = [
        if (cyclomatic > threshold) 'cyclomatic',
        if (cognitive > cognitiveLimit) 'cognitive',
      ];
      if (exceeded.isEmpty) continue;
      final severe =
          cyclomatic >= threshold * 2 || cognitive >= cognitiveLimit * 2;
      findings.add(
        Finding(
          kind: CheckKind.highComplexity,
          severity: severe ? Severity.error : Severity.warning,
          message:
              "Function '${function.symbol}' exceeds ${exceeded.join(' and ')} "
              'complexity limits. It has cyclomatic complexity $cyclomatic '
              '(maximum is $threshold), cognitive complexity $cognitive '
              '(maximum is $cognitiveLimit).',
          file: function.relativePath,
          line: function.line,
          symbol: function.symbol,
        ),
      );
    }

    return ComplexityResult(
      maxComplexity: threshold,
      functions: functions,
      findings: findings,
    );
  }
}

abstract final class _Health {
  static const maxComplexityPenalty = 60;
  static const maxFindingsPenalty = 40;

  /// Points lost for each percent of declared functions over the limit.
  static const pointsPerPercentOverLimit = 4;

  /// A function at twice the limit (an error) counts as this many.
  static const errorWeight = 2;

  static const percent = 100;

  static const errorSeverityWeight = 2.0;
  static const warningSeverityWeight = 1.0;
  static const infoSeverityWeight = 0.25;
}

/// The complexity measurements of one package and the health score derived
/// from them.
///
/// The score starts at 100 and loses two capped penalties, both measured
/// against the number of *declared* functions (functions, methods and
/// constructors). Closures are left out of that count: a codebase full of
/// one-line callbacks would otherwise dilute every problem to nothing.
///
/// - **Complexity** (up to 60): 4 points for each percent of declared
///   functions over the limit, a function at twice the limit counting double.
/// - **Findings** (up to 40): 1 point for each weighted finding per hundred
///   declared functions.
class ComplexityResult {
  const ComplexityResult({
    required this.maxComplexity,
    required this.functions,
    required this.findings,
    this.ignoredLocations = const {},
  });

  final int maxComplexity;
  final List<FunctionComplexity> functions;
  final List<Finding> findings;

  /// Ignore a suppressed body in the penalty while retaining the package size.
  final Set<(String, int)> ignoredLocations;

  /// The declared functions, methods and constructors measured.
  int get declaredFunctionCount => functions.where((f) => !f.isClosure).length;

  // Cognitive complexity affects the gate but never the existing score.
  Iterable<FunctionComplexity> get _overLimit => functions.where(
    (function) =>
        function.complexity > maxComplexity &&
        !ignoredLocations.contains((function.relativePath, function.line)),
  );

  Finding healthFinding({
    required Iterable<Finding> otherFindings,
    bool measuredDuplication = true,
    bool measuredDeadCode = true,
  }) {
    final weighted = _weightedFindings(otherFindings);
    final inputs = HealthInputs(
      duplicateTokens: !measuredDuplication
          ? null
          : otherFindings.fold<int>(
              0,
              (sum, f) => sum + (f.duplicateTokens ?? 0),
            ),
      deadSymbols: !measuredDeadCode
          ? null
          : otherFindings.fold<int>(
              0,
              (sum, f) =>
                  sum + (f.kind == CheckKind.deadCode ? 1 : f.groupedSymbols),
            ),
      peakComplexity: functions.fold<int>(
        0,
        (peak, f) => math.max(peak, f.complexity),
      ),
      complexityPenalty: _complexityPenalty(),
      findingsPenalty: _findingPenalty(weighted),
    );
    final health = ProjectHealth(
      ProjectHealth.maxScore -
          inputs.complexityPenalty -
          inputs.findingsPenalty,
      inputs: inputs,
    );

    return Finding(
      kind: CheckKind.projectHealth,
      severity: Severity.info,
      health: health,
      message:
          'Project health score: ${health.score}/${ProjectHealth.maxScore} '
          '(grade ${health.grade}; $declaredFunctionCount function(s) '
          'analysed, ${_overLimit.length} over the complexity limit; '
          'complexity penalty ${inputs.complexityPenalty}; findings penalty '
          '${inputs.findingsPenalty} from '
          '${weighted.toStringAsFixed(1)} weighted findings).'
          '${inputs.summary}',
    );
  }

  int healthScore({required Iterable<Finding> otherFindings}) {
    final score =
        ProjectHealth.maxScore -
        _complexityPenalty() -
        _findingPenalty(_weightedFindings(otherFindings));
    return score.clamp(0, ProjectHealth.maxScore);
  }

  int get _denominator => math.max(1, declaredFunctionCount);

  int _complexityPenalty() {
    final overLimit = _overLimit.fold<int>(
      0,
      (sum, function) =>
          sum +
          (function.complexity >= maxComplexity * 2 ? _Health.errorWeight : 1),
    );
    final percentOverLimit = overLimit * _Health.percent / _denominator;
    return math.min(
      _Health.maxComplexityPenalty,
      (percentOverLimit * _Health.pointsPerPercentOverLimit).round(),
    );
  }

  int _findingPenalty(double weighted) {
    final perHundredFunctions = weighted * _Health.percent / _denominator;
    return math.min(_Health.maxFindingsPenalty, perHundredFunctions.round());
  }

  /// Findings summed by severity and by each finding's own [Finding.weight],
  /// so a copied 800-token function outweighs a repeated import line.
  double _weightedFindings(Iterable<Finding> otherFindings) {
    var weighted = 0.0;
    for (final finding in otherFindings) {
      final bySeverity = switch (finding.severity) {
        Severity.error => _Health.errorSeverityWeight,
        Severity.warning => _Health.warningSeverityWeight,
        Severity.info => _Health.infoSeverityWeight,
      };
      weighted += bySeverity * finding.weight;
    }
    return weighted;
  }
}
