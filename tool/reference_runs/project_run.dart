import 'package:dallow/dallow.dart';

import 'project.dart';

abstract final class _Patterns {
  static final health = RegExp(r'score: (\d+)/100 \(grade ([A-F])');
  static final cycleSize = RegExp(r'among (\d+) files');
  static final complexity = RegExp(r'complexity (\d+)');
  static final duplicateTokens = RegExp(r'\((\d+) tokens\)');
  static final commitSha = RegExp(r'^[0-9a-f]{40}$');
}

/// A project health score and its grade.
class HealthScore {
  const HealthScore({required this.package, required this.score, this.grade});

  /// The package the score belongs to, or null for a single-package project.
  final String? package;
  final int score;
  final String? grade;
}

/// What dallow reported for one [ReferenceProject].
class ProjectRun {
  const ProjectRun({
    required this.project,
    required this.revision,
    required this.dartLines,
    required this.elapsed,
    required this.findings,
  });

  static const _shortShaLength = 7;

  final ReferenceProject project;

  /// The commit that was analysed.
  final String revision;

  /// Lines of Dart source under the analysed directory.
  final int dartLines;
  final Duration elapsed;
  final List<Finding> findings;

  /// The pinned ref when it is a tag, otherwise the abbreviated commit.
  String get revisionLabel => _Patterns.commitSha.hasMatch(project.ref)
      ? revision.substring(0, _shortShaLength)
      : project.ref;

  List<Finding> of(CheckKind kind) =>
      findings.where((finding) => finding.kind == kind).toList();

  int count(CheckKind kind) => of(kind).length;

  /// The dependency findings of every kind.
  List<Finding> get dependencyFindings => [
        ...of(CheckKind.unusedDependency),
        ...of(CheckKind.missingDependency),
        ...of(CheckKind.misplacedDependency),
      ];

  /// One score per analysed package, lowest first.
  List<HealthScore> get healthScores {
    final scores = [
      for (final finding in of(CheckKind.projectHealth))
        if (_Patterns.health.firstMatch(finding.message) case final match?)
          HealthScore(
            package: finding.package,
            score: int.parse(match.group(1)!),
            grade: match.group(2),
          ),
    ];
    return scores..sort((a, b) => a.score.compareTo(b.score));
  }

  /// Import cycles, largest first.
  List<Finding> get cyclesBySize =>
      _descending(CheckKind.circularImport, cycleSizeOf);

  /// Functions over the complexity limit, most complex first.
  List<Finding> get functionsByComplexity =>
      _descending(CheckKind.highComplexity, complexityOf);

  /// Duplicated blocks, longest first.
  List<Finding> get duplicatesBySize =>
      _descending(CheckKind.duplicateCode, duplicateTokensOf);

  static int cycleSizeOf(Finding finding) =>
      _numberIn(finding, _Patterns.cycleSize);

  static int complexityOf(Finding finding) =>
      _numberIn(finding, _Patterns.complexity);

  static int duplicateTokensOf(Finding finding) =>
      _numberIn(finding, _Patterns.duplicateTokens);

  List<Finding> _descending(CheckKind kind, int Function(Finding) measure) =>
      of(kind)..sort((a, b) => measure(b).compareTo(measure(a)));

  static int _numberIn(Finding finding, RegExp pattern) =>
      int.parse(pattern.firstMatch(finding.message)?.group(1) ?? '0');
}
