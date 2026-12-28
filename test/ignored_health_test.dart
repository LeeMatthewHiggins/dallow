import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

void main() {
  const root = 'test/fixtures/ignored_health';

  test(
    'accepted findings lower neither penalty and keep the denominator',
    () async {
      final findings = await analyze(
        root,
        maxComplexity: 1,
        ignores: IgnoreMode.reportUnused,
      );
      final health = findings.single;
      expect(health.health?.score, 100);
      expect(health.message, contains('2 function(s) analysed, 0 over'));
      expect(health.message, contains('0.0 weighted findings'));
    },
  );

  test(
    'raw analysis includes both penalties for the baseline writer',
    () async {
      final findings = await analyze(
        root,
        maxComplexity: 1,
        ignores: IgnoreMode.raw,
      );
      expect(
        findings.map((f) => f.kind),
        containsAll([
          CheckKind.deadCode,
          CheckKind.highComplexity,
          CheckKind.projectHealth,
        ]),
      );
      expect(findings.last.health?.score, 0);
    },
  );

  test(
    'member scores are independent and apply suppressions by default',
    () async {
      final findings = await analyzeWorkspace(
        'test/fixtures/ignored_workspace',
        checks: {Check.complexity},
        maxComplexity: 1,
      );
      expect(
        {
          for (final f in findings)
            if (f.health case final h?) f.package: h.score,
        },
        {'one': 40, 'two': 100},
      );
    },
  );
}
