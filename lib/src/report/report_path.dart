import 'dart:io';

import 'package:dallow/src/finding.dart';
import 'package:path/path.dart' as p;

/// POSIX path from the scan root or the checkout when run by our action.
/// Reporters requiring a location anchor package-wide results to the manifest.
String reportPath(Finding finding) => p.posix.normalize(
  p.posix.join(
    Platform.environment['DALLOW_GITHUB_PROJECT'] ?? '.',
    finding.package ?? '.',
    (finding.file ?? 'pubspec.yaml').replaceAll(r'\', '/'),
  ),
);
