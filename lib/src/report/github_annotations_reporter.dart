import 'dart:io';

import 'package:dallow/src/finding.dart';
import 'package:dallow/src/report/report_path.dart';
import 'package:path/path.dart' as p;

/// Emits one GitHub Actions workflow command per finding.
class GitHubAnnotationsReporter {
  const GitHubAnnotationsReporter();

  String render(List<Finding> findings) => findings.map(_annotation).join('\n');

  String _annotation(Finding finding) {
    final level = switch (finding.severity) {
      Severity.error => 'error',
      Severity.warning => 'warning',
      Severity.info => 'notice',
    };
    final properties = [
      if (finding.file != null) 'file=${_property(_path(finding))}',
      if (finding.file != null && finding.line != null) 'line=${finding.line}',
    ];
    final location = properties.isEmpty ? '' : ' ${properties.join(',')}';
    final package = finding.file == null && finding.package != null
        ? '${finding.package}: '
        : '';
    final message = _data('$package${finding.message}');
    return '::$level$location::[${finding.kind.id}] $message';
  }

  String _path(Finding finding) {
    final project = Platform.environment['DALLOW_GITHUB_PROJECT'] ?? '.';
    return p.posix.normalize(p.posix.join(project, reportPath(finding)));
  }

  // Match @actions/core escaping so filenames and messages cannot inject
  // extra properties or commands, even if the input contains literal "%0A".
  String _data(String value) => value
      .replaceAll('%', '%25')
      .replaceAll('\r', '%0D')
      .replaceAll('\n', '%0A');

  String _property(String value) =>
      _data(value).replaceAll(':', '%3A').replaceAll(',', '%2C');
}
