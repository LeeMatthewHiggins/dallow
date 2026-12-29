import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

import '../tool/reference_runs/project.dart';
import '../tool/reference_runs/project_run.dart';
import '../tool/reference_runs/report.dart';

void main() {
  const tagged = ReferenceProject(
    name: 'Sample',
    slug: 'sample',
    repository: 'https://example.com/sample',
    ref: 'v1.2.3',
  );
  const pinnedBySha = ReferenceProject(
    name: 'Pinned',
    slug: 'pinned',
    repository: 'https://example.com/pinned',
    ref: '0123456789abcdef0123456789abcdef01234567',
  );

  Finding finding(
    CheckKind kind,
    String message, {
    String? file,
    int? line,
    String? symbol,
    String? package,
  }) => Finding(
    kind: kind,
    severity: Severity.warning,
    message: message,
    file: file,
    line: line,
    symbol: symbol,
    package: package,
  );

  ProjectRun runOf(
    List<Finding> findings, {
    ReferenceProject project = tagged,
  }) => ProjectRun(
    project: project,
    revision: '0123456789abcdef0123456789abcdef01234567',
    dartLines: 1234567,
    elapsed: const Duration(milliseconds: 12400),
    findings: findings,
  );

  const report = RunReport(dallowVersion: '9.9.9', environment: 'test');

  Finding healthFinding(int score, {String? package}) => Finding(
    kind: CheckKind.projectHealth,
    severity: Severity.info,
    message: 'Package health',
    package: package,
    health: ProjectHealth(score),
  );

  group('ReferenceProject.parse', () {
    test('applies the defaults to a minimal entry', () {
      final project = ReferenceProject.parse('''
projects:
  - name: Sample
    slug: sample
    repository: https://example.com/sample
    ref: v1.0.0
''').single;

      expect(project.analyzePath, '.');
      expect(project.recursive, isFalse);
      expect(project.pubGetPaths, ['.']);
      expect(project.pubTool, PubTool.dart);
      expect(project.isFlutterSdk, isFalse);
    });

    test('reads every optional key', () {
      final project = ReferenceProject.parse('''
projects:
  - name: Mono
    slug: mono
    repository: https://example.com/mono
    ref: v2.0.0
    analyze: packages
    recursive: true
    pub-get: ['packages/*']
    pub-tool: flutter
    flutter-sdk: true
''').single;

      expect(project.analyzePath, 'packages');
      expect(project.recursive, isTrue);
      expect(project.pubGetPaths, ['packages/*']);
      expect(project.pubTool, PubTool.flutter);
      expect(project.isFlutterSdk, isTrue);
    });

    test('resolves the analysed directory when pub-get is omitted', () {
      final project = ReferenceProject.parse('''
projects:
  - name: Nested
    slug: nested
    repository: https://example.com/nested
    ref: v1.0.0
    analyze: app
''').single;

      expect(project.pubGetPaths, ['app']);
    });

    test('rejects an entry without a ref', () {
      expect(
        () => ReferenceProject.parse('''
projects:
  - name: Sample
    slug: sample
    repository: https://example.com/sample
'''),
        throwsFormatException,
      );
    });

    test('the bundled project list parses', () {
      final projects = ReferenceProject.load(
        'tool/reference_runs/projects.yaml',
      );

      expect(projects, isNotEmpty);
      expect(
        projects.map((project) => project.slug).toSet(),
        hasLength(projects.length),
      );
    });
  });

  group('ProjectRun', () {
    test(
      'labels a tagged project by its tag and a pinned one by its commit',
      () {
        expect(runOf(const []).revisionLabel, 'v1.2.3');
        expect(runOf(const [], project: pinnedBySha).revisionLabel, '0123456');
      },
    );

    test('reads structured health scores, lowest first', () {
      final run = runOf([
        healthFinding(90, package: 'a'),
        healthFinding(62, package: 'b'),
      ]);

      expect(run.healthScores.map((health) => health.score), [62, 90]);
      expect(run.healthScores.first.grade, 'D');
      expect(run.healthScores.first.package, 'b');
    });

    test('orders cycles, complexity and duplication by size', () {
      final run = runOf([
        finding(CheckKind.circularImport, 'Dependency cycle among 2 files: a'),
        finding(CheckKind.circularImport, 'Dependency cycle among 40 files: b'),
        finding(CheckKind.highComplexity, "Function 'a' has complexity 12;"),
        finding(CheckKind.highComplexity, "Function 'b' has complexity 30;"),
        finding(CheckKind.duplicateCode, 'Duplicated code block (60 tokens)'),
        finding(CheckKind.duplicateCode, 'Duplicated code block (900 tokens)'),
      ]);

      expect(run.cyclesBySize.map(ProjectRun.cycleSizeOf), [40, 2]);
      expect(
        run.functionsByComplexity.map(ProjectRun.complexityOf),
        [30, 12],
      );
      expect(
        run.duplicatesBySize.map(ProjectRun.duplicateTokensOf),
        [900, 60],
      );
    });

    test('groups all dependency kinds together', () {
      final run = runOf([
        finding(CheckKind.unparseablePubspec, 'invalid'),
        finding(CheckKind.unusedDependency, 'unused'),
        finding(CheckKind.unusedDevDependency, 'unused dev'),
        finding(CheckKind.testOnlyDependency, 'test only'),
        finding(CheckKind.missingDependency, 'missing'),
        finding(CheckKind.misplacedDependency, 'misplaced'),
        finding(CheckKind.deadCode, 'dead'),
      ]);

      expect(run.dependencyFindings, hasLength(6));
    });
  });

  group('RunReport.summaryPage', () {
    final run = runOf([
      finding(CheckKind.deadCode, 'dead', file: 'lib/a.dart', line: 3),
      healthFinding(81),
    ]);
    final page = report.summaryPage([run]);

    test('names the dallow version and the environment', () {
      expect(page, contains('dallow 9.9.9 on 1 Dart and Flutter project '));
      expect(page, contains('This run used test.'));
    });

    test('links each project to its page with grouped numbers', () {
      expect(
        page,
        contains(
          '| [Sample](runs/sample.md) | `v1.2.3` | 1,234,567 | 12 s | 2 '
          '| 81 (B) |',
        ),
      );
    });

    test('counts the findings of each kind', () {
      expect(page, contains('| Sample | 1 | 0 | 0 | 0 | 0 |'));
    });

    test('shows the score range of a multi-package project', () {
      final multi = runOf([
        healthFinding(53, package: 'a'),
        healthFinding(100, package: 'b'),
      ]);

      expect(report.summaryPage([multi]), contains('| 53–100 |'));
    });

    test('ends with a single newline', () {
      expect(page, endsWith('functions.\n'));
      expect(page, isNot(endsWith('\n\n')));
    });
  });

  group('RunReport.projectPage', () {
    test('lists unused files and counts them as dead code', () {
      final run = runOf([
        finding(CheckKind.unusedFile, 'unused', file: 'lib/src/a.dart'),
      ]);
      expect(report.projectPage(run), contains('## Unused files (1)'));
      expect(
        report.summaryPage([run]),
        contains('| Sample | 1 | 0 | 0 | 0 | 0 |'),
      );
    });

    test('lists dead code with its package-qualified location', () {
      final page = report.projectPage(
        runOf([
          finding(
            CheckKind.deadCode,
            'dead',
            file: 'lib/src/a.dart',
            line: 7,
            symbol: 'Thing._unused',
            package: 'pkg',
          ),
        ]),
      );

      expect(page, contains('## Dead code (1)'));
      expect(page, contains('| `Thing._unused` | `pkg/lib/src/a.dart:7` |'));
    });

    test('leaves out a section that has no findings', () {
      final page = report.projectPage(runOf(const []));

      expect(page, isNot(contains('## Dead code')));
      expect(page, isNot(contains('## Duplication')));
    });

    test('lists only the largest duplicates and says how many were shown', () {
      final page = report.projectPage(
        runOf([
          for (var tokens = 51; tokens <= 80; tokens++)
            finding(
              CheckKind.duplicateCode,
              'Duplicated code block ($tokens tokens) at a, b.',
              file: 'lib/a.dart',
              line: tokens,
            ),
        ]),
      );

      expect(page, contains('## Duplication (30, top 25 shown)'));
      expect(page, contains('| 80 | `lib/a.dart:80` |'));
      expect(page, isNot(contains('| 55 | `lib/a.dart:55` |')));
    });

    test('names the kind of each dependency problem', () {
      final page = report.projectPage(
        runOf([
          finding(
            CheckKind.unusedDependency,
            'unused',
            file: 'pubspec.yaml',
            symbol: 'path',
          ),
        ]),
      );

      expect(page, contains('| `path` | unused-dependency | — |'));
    });
  });
}
