import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

void main() {
  const root = 'test/fixtures/ignored_workspace';
  const checks = {Check.complexity};

  test('bare root scans honour comments in nested package files', () async {
    final findings = await analyze(
      root,
      checks: checks,
      maxComplexity: 1,
      ignores: IgnoreMode.reportUnused,
    );
    for (final kind in [CheckKind.highComplexity, CheckKind.unusedIgnore]) {
      expect(
        findings.singleWhere((f) => f.kind == kind).file,
        'one/lib/logic.dart',
      );
    }
  });

  test(
    'same relative path in two members keeps ignores and stale reports local',
    () async {
      final findings = await analyzeWorkspace(
        root,
        checks: checks,
        maxComplexity: 1,
        ignores: IgnoreMode.reportUnused,
      );
      for (final kind in [CheckKind.highComplexity, CheckKind.unusedIgnore]) {
        final finding = findings.singleWhere((f) => f.kind == kind);
        expect(finding.package, 'one');
        expect(finding.file, 'lib/logic.dart');
      }
    },
  );
}
