import 'package:dallow/src/finding.dart';
import 'package:dallow/src/report/report_path.dart';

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
      if (finding.file != null) 'file=${_property(reportPath(finding))}',
      if (finding.file != null && finding.line != null) 'line=${finding.line}',
    ];
    final location = properties.isEmpty ? '' : ' ${properties.join(',')}';
    final package = finding.file == null && finding.package != null
        ? '${finding.package}: '
        : '';
    final message = _data('$package${finding.message}');
    return '::$level$location::[${finding.kind.id}] $message';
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
