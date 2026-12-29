import 'dart:convert';
import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  File file(String name) => File(p.join(root.path, name));

  setUp(() {
    root = Directory.systemTemp.createTempSync('dallow_duplicates_');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  Future<DuplicationStats> scan({int minLines = 1}) async {
    final stats = DuplicationStats();
    await analyze(
      root.path,
      checks: {Check.duplication},
      minBlockSize: 8,
      minLines: minLines,
      duplicationStats: stats,
    );
    return stats;
  }

  test(
    'coverage counts overlapping matches once and ignores directives',
    () async {
      file('a.dart').writeAsStringSync('''
import 'dart:math';
int x = 1 + a * b - c ~/ d % e | f;
int y = 1 + a * b & c;
final z = a * b - c ~/ d % e | f;
''');
      final stats = await scan();
      // All 17 tokens of x, the first 8 of y and the last 12 of z.
      expect(stats.scannedTokens, 43);
      expect(stats.duplicatedTokens, 37);
      expect(stats.percent, 3700 / 43);
    },
  );

  test(
    'a file too small for duplication still counts towards the total',
    () async {
      expect((await scan()).percent, 0);
      file('a.dart').writeAsStringSync('int x = 1;');
      final stats = await scan();
      expect(stats.scannedTokens, 5);
      expect(stats.duplicatedTokens, 0);
    },
  );

  test('each occurrence must span the minimum number of lines', () async {
    file('a.dart').writeAsStringSync('''
int a(int x) => x + 1;
int b(int y) =>
  y + 2;
int c(int z) =>
  z + 3;
''');
    final stats = await scan(minLines: 2);
    expect(stats.scannedTokens, 33);
    expect(stats.duplicatedTokens, 22);
    expect((await scan(minLines: 3)).percent, 0);
    expect((await scan()).percent, 100);
  });

  group('duplication CLI', timeout: const Timeout(Duration(minutes: 2)), () {
    late String command;
    setUpAll(() async {
      final temp = Directory.systemTemp.createTempSync('dallow_cli_');
      addTearDown(() => temp.deleteSync(recursive: true));
      command = p.join(temp.path, 'dallow.dill');
      final result = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'kernel',
        'bin/dallow.dart',
        '-o',
        command,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    });

    Future<ProcessResult> run(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      [command, 'duplication', root.path, '--fail-on', 'never', ...args],
    );

    setUp(() {
      file('dallow.yaml').writeAsStringSync('''
duplication:
  min-block-size: 8
  min-lines: 1
  threshold: 99.5
''');
      file('copies.dart').writeAsStringSync('''
int a(int x) => x + 1;
int b(int y) => y + 2;
''');
    });

    test(
      'exceeding the configured limit fails even with --fail-on never',
      () async {
        final result = await run(['--format', 'json']);
        expect(result.exitCode, 1, reason: '${result.stderr}');
        expect(result.stderr, contains('99.5%'));
        final report = jsonDecode(result.stdout as String) as Map;
        final summary = report['summary'] as Map;
        expect(summary['duplicationPercent'], 100);
        expect(summary['scannedTokens'], 22);
        expect(summary['duplicatedTokens'], 22);
      },
    );

    test(
      'accepts exactly the limit and prints coverage in the summary',
      () async {
        final result = await run(['--threshold', '100']);
        expect(result.exitCode, 0);
        expect(result.stdout, contains('Duplication: 100.00%'));
      },
    );

    test(
      'the line override removes short matches but still reports zero',
      () async {
        final result = await run(['--min-lines', '2']);
        expect(result.exitCode, 0);
        expect(result.stdout, isNot(contains('[duplicate-code]')));
        expect(result.stdout, contains('Duplication: 0.00%'));
      },
    );

    test('rejects invalid thresholds and line counts', () async {
      for (final raw in ['NaN', 'Infinity', '-1', '101', 'three']) {
        expect((await run(['--threshold', raw])).exitCode, 64);
      }
      expect((await run(['--min-lines', '0'])).exitCode, 64);
    });
  });
}
