import 'dart:convert';

import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

void main() {
  const rows = [Hotspot(file: 'lib/a.dart', commits: 5, complexity: 17)];

  test('console shows the score alongside both inputs', () {
    final text = Reporter(ReportFormat.console, hotspots: rows).render([]);
    expect(text, contains('Hotspots'));
    expect(text, contains('85  lib/a.dart  (5 commits × 17 complexity)'));
  });

  test('Markdown uses a separate table even with no findings', () {
    final report = Reporter(ReportFormat.markdown, hotspots: rows).render([]);
    expect(report, contains('## Hotspots'));
    expect(report, contains('| `lib/a.dart` | 5 | 17 | 85 |'));
  });

  test('JSON distinguishes no matches from no hotspot request', () {
    final empty = Reporter(ReportFormat.json, hotspots: const []).render([]);
    final plain = Reporter(ReportFormat.json).render([]);
    expect(jsonDecode(empty), containsPair('hotspots', isEmpty));
    expect(jsonDecode(plain), isNot(contains('hotspots')));
  });
}
