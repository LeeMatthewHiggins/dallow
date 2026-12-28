import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final layered = p.absolute('test', 'fixtures', 'layered');
  const onlyBoundaries = {Check.boundaries};

  test('layered flags imports and exports at their directive lines', () async {
    final result = await analyze(layered);
    final violations = result.where(
      (f) => f.kind == CheckKind.boundaryViolation,
    );
    expect(
      violations.map((f) => (f.file, f.line)),
      [
        ('lib/data/store.dart', 1),
        ('lib/data/store.dart', 3),
        ('lib/domain/model.dart', 4),
        ('lib/domain/model.dart', 5),
        ('lib/unassigned.dart', null),
      ],
    );
    expect(violations.first.message, contains('lib/presentation/view.dart'));
    expect(violations.elementAt(3).message, contains('lib/data/api.g.dart'));
    expect(
      violations.last.message,
      contains('does not match any boundary zone'),
    );
  });

  test('excluded sources still participate as import targets', () async {
    final results = await analyze(
      layered,
      checks: onlyBoundaries,
      config: const DallowConfig(
        boundaries: BoundaryConfig.layered,
        exclude: ['lib/data/**', 'lib/presentation/**', 'lib/unassigned.dart'],
      ),
    );
    expect(results.map((f) => (f.file, f.line)), [
      ('lib/domain/model.dart', 4),
      ('lib/domain/model.dart', 5),
    ]);
    expect(results.last.message, contains('lib/data/api.g.dart'));
  });

  test(
    'feature-first protects internals and keeps shared code independent',
    () async {
      final result = await analyze(
        p.absolute('test', 'fixtures', 'feature_first'),
        checks: onlyBoundaries,
      );
      expect(result.map((f) => (f.file, f.line)), [
        ('lib/features/basket/basket.dart', 4),
        ('lib/shared/common.dart', 1),
      ]);
    },
  );

  test(
    'custom zones use the first matching glob and per-file severity',
    () async {
      final result = await analyze(
        layered,
        checks: onlyBoundaries,
        config: DallowConfig.parse('''
exclude: [lib/unassigned.dart]
boundaries:
  zones:
    ui: [lib/presentation/**]
    core: [lib/**]
  rules:
    ui: [core]
    core: []
rules:
  boundary-violation: error
overrides:
  - files: [lib/data/**]
    rules: {boundary-violation: off}
'''),
      );
      expect(result.single.kind, CheckKind.boundaryViolation);
      expect(result.single.file, 'lib/domain/model.dart');
      expect(result.single.severity, Severity.error);
    },
  );

  test('boundaries are opt-in', () async {
    final result = await analyze(
      layered,
      checks: onlyBoundaries,
      config: DallowConfig.defaults,
    );
    expect(result, isEmpty);
  });

  test('rejects unknown presets, invalid globs and unknown zone names', () {
    for (final yaml in [
      '{preset: unknown}',
      '{preset: layered, rules: {}}',
      '{preset: layered, typo: true}',
      '{zones: {a: ["{"]}, rules: {}}',
      '{zones: {a: [lib/**]}, rules: {b: [a]}}',
      '{zones: {a: [lib/**]}, rules: {a: [b]}}',
    ]) {
      expect(
        () => DallowConfig.parse('boundaries: $yaml'),
        throwsA(isA<ConfigException>()),
        reason: yaml,
      );
    }
  });
}
