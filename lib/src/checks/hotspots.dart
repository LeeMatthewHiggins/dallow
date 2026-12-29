import 'dart:io';

import 'package:dallow/src/gate/finding_filter.dart';
import 'package:dallow/src/graph/code_graph.dart';
import 'package:path/path.dart' as p;

/// A file ranked by its recent commit count and current complexity.
class Hotspot {
  const Hotspot({
    required this.file,
    required this.commits,
    required this.complexity,
  });

  final String file;
  final int commits;
  final int complexity;
  int get score => commits * complexity;

  Map<String, Object> toJson() => {
    'file': file,
    'commits': commits,
    'complexity': complexity,
    'score': score,
  };
}

/// Collects the complexity measurements of a run using one Git history query.
/// Pass a fresh instance to each analysis, including a recursive run.
class Hotspots {
  Hotspots._(this._root, this._commits, this._minCommits, this._limit);

  static const defaultSince = '6 months ago';
  static const defaultLimit = 10;
  static const defaultMinCommits = 1;

  final String _root;
  final Map<String, int> _commits;
  final int _minCommits;
  final int _limit;
  final Map<String, int> _complexity = {};

  /// Counts commits touching each Dart path since the Git date [since].
  /// Paths are relative to the analysed root, even inside a larger repo.
  static Future<Hotspots> fromGit(
    String root, {
    String since = defaultSince,
    int minCommits = defaultMinCommits,
    int limit = defaultLimit,
  }) async {
    if (since.trim().isEmpty || minCommits < 1 || limit < 1) {
      throw const GateException(
        'Hotspots require a Git date and positive --min-commits and --top.',
      );
    }
    final path = p.normalize(p.absolute(root));
    final ProcessResult log;
    try {
      log = await Process.run('git', [
        'log',
        '--since=$since',
        '--relative',
        '--no-renames',
        '--name-only',
        '--format=',
        '-z',
        '--',
        '*.dart',
      ], workingDirectory: path);
    } on ProcessException catch (error) {
      throw GateException('Could not run Git for --hotspots: ${error.message}');
    }
    if (log.exitCode != 0) {
      throw GateException(
        '--hotspots needs a Git work tree with history at $path. '
        '${log.stderr.toString().trim()}',
      );
    }
    final counts = <String, int>{};
    // --name-only emits a path once per commit. NUL separators preserve
    // whitespace, quotes and non-ASCII names without Git's path quoting.
    for (final file in (log.stdout as String).split('\x00')) {
      if (file.isNotEmpty) counts[file] = (counts[file] ?? 0) + 1;
    }
    return Hotspots._(path, counts, minCommits, limit);
  }

  /// Adds every in-scope body, including those below the warning threshold.
  void add(String packageRoot, Iterable<FunctionComplexity> functions) {
    final package = p.relative(packageRoot, from: _root);
    final totals = <String, int>{};
    for (final function in functions) {
      final path = p.normalize(p.join(package, function.relativePath));
      final file = p.split(path).join('/');
      if ((_commits[file] ?? 0) < _minCommits) continue;
      totals[file] = (totals[file] ?? 0) + function.complexity;
    }
    _complexity.addAll(totals);
  }

  /// Highest scores first, with a stable path tie-breaker across packages.
  List<Hotspot> get ranked {
    final rows =
        [
          for (final entry in _complexity.entries)
            Hotspot(
              file: entry.key,
              commits: _commits[entry.key]!,
              complexity: entry.value,
            ),
        ]..sort((a, b) {
          final byScore = b.score.compareTo(a.score);
          return byScore == 0 ? a.file.compareTo(b.file) : byScore;
        });
    return rows.take(_limit).toList();
  }
}
