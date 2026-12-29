import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final fixture = p.absolute('test', 'fixtures', 'annotations');

  test('annotations keep types, individual members and dependencies', () async {
    final results = await analyze(
      fixture,
      checks: {Check.deadCode},
      config: DallowConfig.parse('''
dead-code:
  used-annotations: [RoutePage, injectable]
'''),
    );
    expect(
      results.map((f) => f.symbol),
      unorderedEquals([
        '_other',
        'Service.stop',
        'unrelated',
        'Registry.unused',
        'Destination.unused',
      ]),
    );
  });

  test('custom annotations have no effect by default', () async {
    final results = await analyze(fixture, checks: {Check.deadCode});
    expect(
      results.map((f) => f.symbol),
      containsAll([
        'Home',
        '_load',
        '_named',
        '_factory',
        'Service',
        'Registry',
        '_initialise',
        'Destination',
      ]),
    );
  });

  test('rejects a malformed annotation list or unknown dead-code key', () {
    for (final yaml in [
      'dead-code: {used-annotations: RoutePage}',
      'dead-code: {used-annotations: [false]}',
      'dead-code: {annotations: [RoutePage]}',
    ]) {
      expect(() => DallowConfig.parse(yaml), throwsA(isA<ConfigException>()));
    }
  });
}
