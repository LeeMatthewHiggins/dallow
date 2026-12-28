import 'package:dallow/src/finding.dart';

/// Renders a self-contained SVG badge for a package's [health].
///
/// The output depends only on the score, so a project can check the badge
/// into version control and compare it with a fresh render in CI.
String renderHealthBadge(ProjectHealth health) {
  final grade = health.grade;
  final colour = _Badge.colours[grade]!;
  final value = '${health.score}/${ProjectHealth.maxScore} ($grade)';
  final label = 'Dallow score: $value';

  return '''
<svg xmlns="http://www.w3.org/2000/svg" width="144" height="20" viewBox="0 0 144 20" role="img" aria-label="$label">
  <title>$label</title>
  <path fill="#253347" d="M3 0H64V20H3Q0 20 0 17V3Q0 0 3 0Z"/>
  <path fill="$colour" d="M64 0H141Q144 0 144 3V17Q144 20 141 20H64Z"/>
  <path fill="#67e8f9" d="M5 10H8L10 4H11.5L14 13L16 7H17.5L18.5 10H21V11.5H17.5L16.8 9.5L14.7 16H13.2L10.7 7L9 11.5H5Z"/>
  <g fill="#fff" text-anchor="middle" font-family="Verdana,DejaVu Sans,sans-serif" font-size="11" aria-hidden="true">
    <text x="42" y="14">dallow</text>
    <text x="104" y="14">$value</text>
  </g>
</svg>
''';
}

abstract final class _Badge {
  static const colours = {
    'A': '#087853',
    'B': '#1469a6',
    'C': '#916000',
    'D': '#b3440c',
    'F': '#bf2442',
  };
}
