import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final fixture = p.absolute('test', 'fixtures', 'unused_file');

  test('groups only files with no reachable declarations', () async {
    final results = await analyze(fixture, checks: {Check.deadCode});
    final file = results.singleWhere((f) => f.kind == CheckKind.unusedFile);
    expect(file.file, 'lib/src/orphan.dart');
    expect(file.line, 2);
    expect(file.symbol, isNull);
    expect(file.groupedSymbols, 3);
    expect(file.severity, Severity.warning);
    expect(
      results.where((f) => f.kind == CheckKind.deadCode).map((f) => f.symbol),
      unorderedEquals([
        'unused',
        '_unusedInBarrel',
        '_unusedWithExtension',
        'dead',
      ]),
    );
  });

  test('keeps the defining library when an exported part is live', () async {
    final results = await analyze(fixture, checks: {Check.deadCode});
    final root = results.singleWhere((f) => f.file == 'lib/src/root.dart');
    expect(root.kind, CheckKind.deadCode);
    expect(root.symbol, 'dead');
    expect(results.where((f) => f.file == 'lib/src/child.dart'), isEmpty);
  });

  test('controls unused-file separately from dead-code', () async {
    final results = await analyze(
      fixture,
      checks: {Check.deadCode},
      config: DallowConfig.parse('rules: {unused-file: error, dead-code: off}'),
    );
    expect(results.single.kind, CheckKind.unusedFile);
    expect(results.single.severity, Severity.error);
  });
}
