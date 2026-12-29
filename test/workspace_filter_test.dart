import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final root = p.absolute('test', 'fixtures', 'nested_repo');
  final discovery = discoverWorkspace(root);

  List<String> select(List<String> patterns, [Set<String>? changes]) =>
      selectWorkspace(
        root,
        discovery,
        patterns: patterns,
        changedFiles: changes,
      ).packageRoots.map((dir) => p.relative(dir, from: root)).toList();

  test('takes the union of includes and gives exclusions precedence', () {
    expect(select(['app', 'tools/*']), ['app', 'tools/gen']);
    expect(select(['!tools/**']), ['.', 'app']);
    expect(select(['!app', '{app,tools}/**', 'app']), ['tools/gen']);
  });

  test('only the deepest owner of each changed file is selected', () {
    expect(select([], {'tools/gen/lib/a.dart'}), ['tools/gen']);
    expect(select([], {'app/README.md', 'root.txt'}), ['.', 'app']);
  });

  test('root configuration changes affect all selected members', () {
    for (final file in [
      'dallow.yaml',
      'analysis_options.yaml',
      'pubspec.yaml',
    ]) {
      expect(select([], {file}), ['.', 'app', 'tools/gen']);
      expect(select(['app'], {file}), ['app']);
    }
    expect(select([], {'app/dallow.yaml'}), ['app']);
  });

  test('only invalid or unmatched patterns fail selection', () {
    for (final pattern in ['[', '!', 'unknown']) {
      expect(() => select([pattern]), throwsA(isA<GateException>()));
    }
    expect(() => select(['unknown'], {}), throwsA(isA<GateException>()));
    expect(select(['app'], {'tools/gen/a.dart'}), isEmpty);
    expect(select([], {}), isEmpty);
  });

  test(
    'changed files and baselines distinguish matching paths in siblings',
    () {
      const finding = Finding(
        kind: CheckKind.deadCode,
        severity: Severity.warning,
        message: 'unused',
        file: 'lib/file.dart',
      );
      final a = finding.withPackage('a');
      final b = finding.withPackage('b');
      expect(changedSinceFilter({'a/lib/file.dart'})([a, b]), [a]);
      final baseline = Baseline.parse(encodeBaseline([a]));
      expect(baseline.apply([a, b]), [b]);
      expect(Baseline.parse(encodeBaseline([finding])).suppresses(a), isTrue);
    },
  );
}
