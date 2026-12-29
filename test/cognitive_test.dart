import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final fixture = p.absolute('test', 'fixtures', 'cognitive');
  late Map<String, int> cognitive;

  setUpAll(() async {
    final graph = await CodeGraph.build(fixture);
    cognitive = {
      for (final body in graph.functions) body.symbol: body.cognitiveComplexity,
    };
  });

  test('nested branches cost more than early returns and else-if chains', () {
    expect(cognitive['nested'], 6);
    expect(cognitive['early'], 3);
    expect(cognitive['branch'], 3);
  });

  test('collection branches count like statements', () {
    expect(cognitive['chainElement'], 5);
    expect(cognitive['elementElse'], 2);
    expect(cognitive['nestedElements'], 3);
  });

  test('only the loop body contributes a level of nesting', () {
    // One for the loop, one for its ternary condition and two for the if.
    expect(cognitive['loopCondition'], 4);
  });

  test('counts a flat switch once, including switch expressions', () {
    expect(cognitive['flat'], 1);
    expect(cognitive['expression'], 1);
  });

  test('counts boolean operator runs in source order', () {
    expect(cognitive['simple'], 1);
    expect(cognitive['mixed'], 3);
    expect(cognitive['grouped'], 3);
  });

  test('measures closures separately', () {
    expect(cognitive['inner'], 1);
    final closure = cognitive.keys.singleWhere(
      (key) => key.contains('<closure>'),
    );
    expect(cognitive[closure], 1);
  });

  test('a cognitive-only violation leaves health unchanged', () async {
    final findings = await analyze(fixture, checks: {Check.complexity});
    final warning = findings.singleWhere(
      (f) => f.kind == CheckKind.highComplexity,
    );
    expect(warning.symbol, 'nested');
    expect(warning.severity, Severity.warning);
    expect(warning.message, contains('exceeds cognitive'));
    expect(warning.message, contains('cyclomatic complexity 4'));
    expect(warning.message, contains('cognitive complexity 6'));
    expect(findings.last.health?.score, 100);
  });

  test(
    'the configured limit can be overridden up to the exact value',
    () async {
      final findings = await analyze(
        fixture,
        checks: {Check.complexity},
        maxCognitive: 6,
      );
      expect(findings.single.health?.score, 100);
    },
  );

  test(
    'reports a single violation when both metrics exceed their limits',
    () async {
      final findings = await analyze(
        fixture,
        checks: {Check.complexity},
        maxComplexity: 3,
        maxCognitive: 3,
      );
      final nested = findings.singleWhere((f) => f.symbol == 'nested');
      expect(nested.severity, Severity.error);
      expect(nested.message, contains('exceeds cyclomatic and cognitive'));
      final comparison = await analyze(
        fixture,
        checks: {Check.complexity},
        maxComplexity: 3,
        maxCognitive: 6,
      );
      expect(comparison.last.health?.score, findings.last.health?.score);
    },
  );
}
