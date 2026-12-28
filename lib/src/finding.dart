/// The category of analysis that produced a [Finding].
enum CheckKind {
  deadCode('dead-code'),
  unparseablePubspec('unparseable-pubspec'),
  unusedFile('unused-file'),
  unusedDependency('unused-dependency'),
  unusedDevDependency('unused-dev-dependency'),
  testOnlyDependency('test-only-dependency'),
  missingDependency('missing-dependency'),
  misplacedDependency('misplaced-dependency'),
  circularImport('circular-import'),
  boundaryViolation('boundary-violation'),
  duplicateCode('duplicate-code'),
  highComplexity('high-complexity'),
  projectHealth('project-health'),
  unusedIgnore('unused-ignore'),
  unresolvedSource('unresolved-source');

  const CheckKind(this.id);

  /// Stable identifier used in machine-readable output.
  final String id;
}

/// The severity of a [Finding], driving the process exit code.
enum Severity {
  error,
  warning,
  info;

  String get label => name;
}

/// The health score of one package, with its corresponding letter grade.
final class ProjectHealth {
  ProjectHealth(int score, {this.inputs})
    : score = RangeError.checkValueInInterval(score, 0, maxScore, 'score');

  static const maxScore = 100;
  static const _grades = {'A': 90, 'B': 80, 'C': 70, 'D': 60};

  final int score;

  /// Present when the health score comes from a package analysis.
  final HealthInputs? inputs;

  String get grade {
    for (final MapEntry(key: grade, value: lowest) in _grades.entries) {
      if (score >= lowest) return grade;
    }
    return 'F';
  }
}

/// Measurements behind the project health score.
final class HealthInputs {
  const HealthInputs({
    required this.duplicateTokens,
    required this.deadSymbols,
    required this.peakComplexity,
    required this.complexityPenalty,
    required this.findingsPenalty,
  });

  final int? duplicateTokens;
  final int? deadSymbols;
  final int peakComplexity;
  final int complexityPenalty;
  final int findingsPenalty;

  String get summary {
    final measurements = [
      if (duplicateTokens != null) '$duplicateTokens duplicate tokens',
      if (deadSymbols != null) '$deadSymbols dead symbols',
      'peak complexity $peakComplexity',
    ];
    return " ${measurements.join(', ')}.";
  }

  Map<String, int> toJson() => {
    'duplicateTokens': ?duplicateTokens,
    'deadSymbols': ?deadSymbols,
    'peakComplexity': peakComplexity,
    'complexityPenalty': complexityPenalty,
    'findingsPenalty': findingsPenalty,
  };
}

/// A single result of analysis.
class Finding {
  const Finding({
    required this.kind,
    required this.severity,
    required this.message,
    this.file,
    this.line,
    this.symbol,
    this.package,
    this.health,
    this.weight = 1,
    this.duplicateTokens,
    this.groupedFindings = const [],
  }) : assert(
         health == null || kind == CheckKind.projectHealth,
         'Only project-health findings carry a score.',
       );

  final CheckKind kind;
  final Severity severity;
  final String message;

  /// Path relative to the analysed package root, when applicable.
  final String? file;
  final int? line;

  /// The named element the finding refers to, when applicable.
  final String? symbol;

  /// The member package this finding belongs to, as a path relative to the
  /// scanned workspace root (`.` for the root package). Set only in recursive
  /// (`--recursive`) runs; null for a single-package analysis, keeping that
  /// output unchanged.
  final String? package;

  /// The score and grade for a [CheckKind.projectHealth] finding.
  final ProjectHealth? health;

  /// How much this finding counts towards the project health score, relative
  /// to a plain finding of its severity. Most findings weigh 1; a duplicated
  /// block weighs its size in multiples of the minimum reportable block, so
  /// a copied 800-token function costs far more than a repeated import line.
  /// Not part of the serialised output.
  final double weight;

  /// Length of a repeated block, counted once per reported group.
  final int? duplicateTokens;

  /// Top-level declarations represented by an unused-file finding.
  final List<Finding> groupedFindings;

  int get groupedSymbols => groupedFindings.length;

  /// Returns a copy of this finding attributed to [package].
  Finding withPackage(String package) => _copy(package: package);

  /// Returns a copy of this finding reported at [severity].
  Finding withSeverity(Severity severity) => _copy(severity: severity);

  Finding _copy({String? package, Severity? severity}) => Finding(
    kind: kind,
    severity: severity ?? this.severity,
    message: message,
    file: file,
    line: line,
    symbol: symbol,
    package: package ?? this.package,
    health: health,
    weight: weight,
    duplicateTokens: duplicateTokens,
    groupedFindings: groupedFindings,
  );

  Map<String, Object?> toJson() => {
    if (package != null) 'package': package,
    'kind': kind.id,
    'severity': severity.label,
    'message': message,
    if (health case final value?) ...{
      'score': value.score,
      'grade': value.grade,
      if (value.inputs case final inputs?) 'inputs': inputs.toJson(),
    },
    if (file != null) 'file': file,
    if (line != null) 'line': line,
    if (symbol != null) 'symbol': symbol,
  };
}

/// Orders findings by file, then by line, for stable report output.
int compareFindingsByLocation(Finding a, Finding b) {
  final byFile = (a.file ?? '').compareTo(b.file ?? '');
  if (byFile != 0) return byFile;
  return (a.line ?? 0).compareTo(b.line ?? 0);
}
