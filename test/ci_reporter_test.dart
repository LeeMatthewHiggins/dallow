import 'dart:convert';

import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

void main() {
  const source = Finding(
    kind: CheckKind.deadCode,
    severity: Severity.warning,
    message: 'Unused field',
    file: r'lib\box.dart',
    line: 4,
    package: 'packages/a',
  );
  const dependency = Finding(
    kind: CheckKind.missingDependency,
    severity: Severity.error,
    message: 'Missing dependency',
    file: 'pubspec.yaml',
  );
  const health = Finding(
    kind: CheckKind.projectHealth,
    severity: Severity.info,
    message: 'Score',
    package: 'packages/a',
  );
  const findings = [source, dependency, health];

  group('GitHub Actions annotations', () {
    final reporter = Reporter(ReportFormat.githubAnnotations);

    test('uses the CLI name and emits valid commands at each scope', () {
      expect(ReportFormat.githubAnnotations.flag, 'github-annotations');
      expect(reporter.render(findings).split('\n'), [
        '::warning file=packages/a/lib/box.dart,line=4::[dead-code] Unused field',
        '::error file=pubspec.yaml::[missing-dependency] Missing dependency',
        '::notice::[project-health] packages/a: Score',
      ]);
      expect(reporter.render([]), isEmpty);
    });

    test('escapes control characters before emitting one annotation', () {
      const finding = Finding(
        kind: CheckKind.deadCode,
        severity: Severity.warning,
        message: 'a%0A\r\n::warning::another',
        file: 'a,b:c%\n.dart',
      );
      expect(
        reporter.render([finding]),
        '::warning file=a%2Cb%3Ac%25%0A.dart::[dead-code] '
        'a%250A%0D%0A::warning::another',
      );
    });
  });

  group('GitLab Code Quality', () {
    final reporter = Reporter(ReportFormat.codeclimate);
    List<Map<String, Object?>> issues(List<Finding> findings) =>
        (jsonDecode(reporter.render(findings)) as List<Object?>)
            .cast<Map<String, Object?>>();

    test('emits an array including unlocated findings', () {
      expect(issues([]), isEmpty);
      final rows = issues(findings);
      expect(rows.first, {
        'description': source.message,
        'check_name': 'dead-code',
        'fingerprint': fingerprintOf(source),
        'severity': 'minor',
        'location': {
          'path': 'packages/a/lib/box.dart',
          'lines': {'begin': 4},
        },
      });
      expect(rows[1]['severity'], 'major');
      expect(rows[1]['location'], {
        'path': 'pubspec.yaml',
        'lines': {'begin': 1},
      });
      expect(rows.last['severity'], 'info');
      expect(rows.last['location'], {
        'path': 'packages/a/pubspec.yaml',
        'lines': {'begin': 1},
      });
    });

    test('identical findings in siblings have distinct stable IDs', () {
      final siblings = [source, source.withPackage('packages/b')];
      final rows = issues(siblings);
      expect(rows, issues(siblings));
      expect(rows.first['fingerprint'], isNot(rows.last['fingerprint']));
    });
  });
}
