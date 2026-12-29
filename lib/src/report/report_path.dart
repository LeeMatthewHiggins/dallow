import 'package:dallow/src/finding.dart';
import 'package:path/path.dart' as p;

/// POSIX path from the scan root, including the package in workspace runs.
/// Reporters requiring a location anchor package-wide results to the manifest.
String reportPath(Finding finding) => p.posix.normalize(
  p.posix.join(
    finding.package ?? '.',
    (finding.file ?? 'pubspec.yaml').replaceAll(r'\', '/'),
  ),
);
