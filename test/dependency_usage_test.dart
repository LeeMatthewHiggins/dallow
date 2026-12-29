import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

void main() {
  Future<List<Finding>> check([String config = '']) => analyze(
    'test/fixtures/dependency_usage',
    checks: {Check.dependencies},
    config: DallowConfig.parse(config),
  );

  test('distinguishes unused and development-only imports', () async {
    final findings = await check();
    expect(
      {for (final f in findings) f.symbol: f.kind},
      {
        'never_used': CheckKind.unusedDependency,
        'only_tests': CheckKind.testOnlyDependency,
        'only_tools': CheckKind.testOnlyDependency,
        'unused_dev': CheckKind.unusedDevDependency,
      },
    );
    expect(findings.every((f) => f.file == 'pubspec.yaml'), isTrue);
    expect(findings.every((f) => f.severity == Severity.warning), isTrue);
  });

  test('treats build hooks and web entrypoints as runtime uses', () async {
    final symbols = (await check()).map((f) => f.symbol);
    expect(symbols, isNot(contains('hooks')));
    expect(symbols, isNot(contains('web')));
  });

  test('keeps generators, lint rules and other non-imported tools', () async {
    final findings = await check();
    final unused = findings.where(
      (f) => f.kind == CheckKind.unusedDevDependency,
    );
    expect(unused.map((f) => f.symbol), ['unused_dev']);
  });

  test('applies dependency ignores and rule severities', () async {
    final findings = await check('''
dependencies:
  ignore: [only_tools, never_used]
rules:
  unused-dev-dependency: off
  test-only-dependency: error
''');
    expect(findings.single.symbol, 'only_tests');
    expect(findings.single.severity, Severity.error);

    final ignored = await check('''
dependencies:
  ignore: [unused_dev]
rules:
  test-only-dependency: off
''');
    expect(ignored.single.symbol, 'never_used');
  });
}
