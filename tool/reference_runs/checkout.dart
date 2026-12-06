import 'dart:io';

import 'package:path/path.dart' as p;

import 'project.dart';

abstract final class _Git {
  static const executable = 'git';
  static const remote = 'origin';
  static const fetched = 'FETCH_HEAD';
  static const metadataDirectory = '.git';
}

abstract final class _Pub {
  static const manifest = 'pubspec.yaml';
  static const everyPackageSuffix = '/*';
  static const flutterRoot = 'FLUTTER_ROOT';
}

/// Thrown when a command needed to prepare a project fails.
class CheckoutException implements Exception {
  CheckoutException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A project's source at its pinned revision, with dependencies resolved.
class Checkout {
  Checkout(this.project, {required String workDirectory})
      : directory = p.join(workDirectory, project.slug);

  final ReferenceProject project;

  /// Where the project is checked out.
  final String directory;

  /// The directory dallow analyses.
  String get analyzeDirectory =>
      p.normalize(p.join(directory, project.analyzePath));

  /// Fetches the pinned revision and resolves dependencies. Returns the
  /// commit that was checked out.
  Future<String> prepare() async {
    await _fetch();
    for (final target in _pubGetDirectories()) {
      await _pubGet(target);
    }
    return _git(['rev-parse', 'HEAD']);
  }

  /// Fetches only the pinned commit: the history is not needed, and a ref
  /// can be a tag or a SHA.
  Future<void> _fetch() async {
    Directory(directory).createSync(recursive: true);
    if (!Directory(p.join(directory, _Git.metadataDirectory)).existsSync()) {
      await _git(['init', '--quiet']);
      await _git(['remote', 'add', _Git.remote, project.repository]);
    }
    await _git(['fetch', '--quiet', '--depth', '1', _Git.remote, project.ref]);
    await _git(['checkout', '--quiet', '--force', _Git.fetched]);
  }

  List<String> _pubGetDirectories() => [
        for (final path in project.pubGetPaths)
          if (path.endsWith(_Pub.everyPackageSuffix))
            ..._packagesIn(_parentOf(path))
          else
            p.join(directory, path),
      ];

  String _parentOf(String everyPackagePath) => p.join(
        directory,
        everyPackagePath.substring(
          0,
          everyPackagePath.length - _Pub.everyPackageSuffix.length,
        ),
      );

  List<String> _packagesIn(String parent) => [
        for (final entry in Directory(parent).listSync())
          if (entry is Directory &&
              File(p.join(entry.path, _Pub.manifest)).existsSync())
            entry.path,
      ]..sort();

  Future<void> _pubGet(String target) => _run(
        project.pubTool.name,
        ['pub', 'get'],
        workingDirectory: target,
        environment: {
          if (project.isFlutterSdk) _Pub.flutterRoot: directory,
        },
      );

  Future<String> _git(List<String> arguments) =>
      _run(_Git.executable, arguments, workingDirectory: directory);

  Future<String> _run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    Map<String, String> environment = const {},
  }) async {
    final result = await Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    if (result.exitCode != 0) {
      throw CheckoutException(
        '$executable ${arguments.join(' ')} failed in $workingDirectory:\n'
        '${result.stderr}',
      );
    }
    return result.stdout.toString().trim();
  }
}
