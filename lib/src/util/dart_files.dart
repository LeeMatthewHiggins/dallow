import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:path/path.dart' as p;

const _skippedDirs = {
  '.dart_tool',
  '.git',
  'build',
  '.fvm',
  'node_modules',
};

/// Lists every `.dart` file belonging to the package at [rootPath].
///
/// Build and tooling directories are skipped, and the walk does not descend
/// into nested packages — any subdirectory carrying its own `pubspec.yaml` is
/// a separate package whose sources belong to it, not to [rootPath].
/// [onLink] lets a caller detect incomplete coverage without following links.
List<String> listDartFiles(String rootPath, {void Function(Link)? onLink}) {
  final root = Directory(rootPath);
  if (!root.existsSync()) return const [];

  final files = <String>[];
  final stack = <Directory>[root];
  while (stack.isNotEmpty) {
    final dir = stack.removeLast();
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        files.add(entity.path);
      } else if (entity is Link) {
        onLink?.call(entity);
      } else if (entity is Directory && _inPackage(entity)) {
        stack.add(entity);
      }
    }
  }
  files.sort();
  return files;
}

bool _inPackage(Directory directory) =>
    !_skippedDirs.contains(p.basename(directory.path)) &&
    !File(p.join(directory.path, 'pubspec.yaml')).existsSync();

/// True when [relativePath] sits under the package `lib/` directory.
bool isUnderLib(String relativePath) {
  final segments = p.split(p.normalize(relativePath));
  return segments.isNotEmpty && segments.first == 'lib';
}

/// The Dart files a check scans for [rootPath]: the file itself when
/// [rootPath] names one, otherwise every file of the package rooted there.
List<String> dartFilesAt(String rootPath) =>
    _isDartFile(rootPath) ? [rootPath] : listDartFiles(rootPath);

/// The directory that paths under [rootPath] are reported relative to: the
/// file's directory when [rootPath] names a file, otherwise [rootPath].
String sourceRootOf(String rootPath) =>
    _isDartFile(rootPath) ? p.dirname(rootPath) : rootPath;

bool _isDartFile(String path) =>
    path.endsWith('.dart') && File(path).existsSync();

/// Parses the Dart file at [path] without resolving it. Syntax errors are
/// tolerated, so a file that does not compile is still scanned.
ParseStringResult parseDartFile(String path) => parseString(
  content: File(path).readAsStringSync(),
  featureSet: FeatureSet.latestLanguageVersion(),
  path: path,
  throwIfDiagnostics: false,
);
