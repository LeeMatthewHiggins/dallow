import 'dart:convert';

import 'package:dallow/src/finding.dart';
import 'package:dallow/src/gate/fingerprint.dart';
import 'package:dallow/src/report/report_path.dart';

/// Renders the Code Climate JSON subset accepted by GitLab Code Quality.
class CodeClimateReporter {
  const CodeClimateReporter();

  String render(List<Finding> findings) =>
      jsonEncode(findings.map(_issue).toList());

  Map<String, Object> _issue(Finding finding) => {
    'description': finding.message,
    'check_name': finding.kind.id,
    'fingerprint': fingerprintOf(finding),
    'severity': switch (finding.severity) {
      Severity.error => 'major',
      Severity.warning => 'minor',
      Severity.info => 'info',
    },
    'location': {
      'path': reportPath(finding),
      'lines': {'begin': finding.line ?? 1},
    },
  };
}
