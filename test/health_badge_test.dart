import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

void main() {
  test('renders the score and grade as accessible, standalone SVG', () {
    const examples = {100: 'A', 80: 'B', 70: 'C', 60: 'D', 0: 'F'};
    for (final MapEntry(key: score, value: grade) in examples.entries) {
      final health = ProjectHealth(score);
      final svg = renderHealthBadge(health);
      final value = '$score/100 ($grade)';
      expect(svg, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'));
      expect(svg, contains('role="img"'));
      expect(svg, contains('aria-label="Dallow score: $value"'));
      expect(svg, contains('<title>Dallow score: $value</title>'));
      expect(svg, contains('>$value</text>'));
      expect(svg, endsWith('</svg>\n'));
      expect(renderHealthBadge(health), svg);
    }
  });

  test('rejects scores outside the 0–100 range', () {
    expect(() => ProjectHealth(-1), throwsRangeError);
    expect(() => ProjectHealth(101), throwsRangeError);
  });

  test('a workspace or severity override preserves the JSON score', () {
    final finding = Finding(
      kind: CheckKind.projectHealth,
      severity: Severity.info,
      message: 'Health',
      health: ProjectHealth(88),
    ).withSeverity(Severity.warning).withPackage('packages/app');
    expect(finding.toJson(), {
      'kind': 'project-health',
      'severity': 'warning',
      'message': 'Health',
      'score': 88,
      'grade': 'B',
      'package': 'packages/app',
    });
  });
}
