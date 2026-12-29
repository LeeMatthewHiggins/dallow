import 'dart:convert';
import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final fixture = p.absolute('test', 'fixtures', 'complexity');
  const limit = 4;
  const output = 'badges/dallow.svg';
  late String command;
  late Directory dir;

  Directory temporaryDirectory() {
    final temp = Directory.systemTemp.createTempSync('dallow_badge_');
    addTearDown(() => temp.deleteSync(recursive: true));
    return temp;
  }

  File file(String name) => File(p.join(dir.path, name));

  Future<ProcessResult> run(
    List<String> options, {
    String destination = output,
  }) => Process.run(
    Platform.resolvedExecutable,
    [
      command,
      'analyze',
      fixture,
      '--max-complexity',
      '$limit',
      '--fail-on',
      'warning',
      '--format',
      'json',
      '--badge',
      destination,
      ...options,
    ],
    workingDirectory: dir.path,
  );

  List<Map<String, Object?>> findings(ProcessResult result) {
    final report = jsonDecode(result.stdout as String) as Map<String, Object?>;
    return (report['findings']! as List<Object?>).cast<Map<String, Object?>>();
  }

  Future<void> expectUsageError(List<String> options) async {
    final result = await run(options);
    expect(result.exitCode, 64, reason: '${result.stderr}');
    expect(result.stderr, contains('--badge'));
    expect(file(output).existsSync(), isFalse);
  }

  group('analyze --badge', timeout: const Timeout(Duration(minutes: 2)), () {
    // Compile the analyzer once instead of loading it from source per test.
    setUpAll(() async {
      command = p.join(temporaryDirectory().path, 'dallow.dill');
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['compile', 'kernel', 'bin/dallow.dart', '-o', command],
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    });

    setUp(() => dir = temporaryDirectory());

    test('writes the JSON score even when the gate fails', () async {
      final previous = file(output)
        ..createSync(recursive: true)
        ..writeAsStringSync('stale');
      final result = await run([]);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      final health = findings(result).singleWhere(
        (f) => f['kind'] == 'project-health',
      );
      expect(health['score'], 40);
      expect(health['grade'], 'F');
      expect(previous.readAsStringSync(), renderHealthBadge(ProjectHealth(40)));
    });

    test('uses the full score when a baseline hides all findings', () async {
      final all = await analyze(fixture, maxComplexity: limit);
      file('baseline.json').writeAsStringSync(encodeBaseline(all));

      final result = await run(['--baseline', 'baseline.json']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(findings(result), isEmpty);
      expect(file(output).readAsStringSync(), contains('40/100'));
    });

    test('rejects recursive analysis', () async {
      await expectUsageError(['--recursive']);
    });

    test('rejects a non-SVG destination before writing', () async {
      final manifest = file('pubspec.yaml')..writeAsStringSync('name: keep');
      final result = await run([], destination: manifest.path);
      expect(result.exitCode, 64);
      expect(result.stderr, contains('.svg'));
      expect(manifest.readAsStringSync(), 'name: keep');
    });

    test('a failed gate setup preserves the previous badge', () async {
      final previous = file(output)
        ..createSync(recursive: true)
        ..writeAsStringSync('old score');
      final result = await run(['--baseline', 'missing.json']);
      expect(result.exitCode, 64);
      expect(previous.readAsStringSync(), 'old score');
    });

    test('an unchanged score matches its baseline after ignores', () async {
      final args = [
        command,
        'analyze',
        p.absolute('test', 'fixtures', 'ignored_health'),
        '--max-complexity',
        '1',
        '--fail-on',
        'info',
        '--format',
        'json',
      ];
      Future<ProcessResult> check(String option) => Process.run(
        Platform.resolvedExecutable,
        [...args, option, 'baseline.json'],
        workingDirectory: dir.path,
      );
      final saved = await check('--write-baseline');
      expect(saved.exitCode, 0, reason: '${saved.stderr}');
      final raw = Baseline.parse(file('baseline.json').readAsStringSync());
      expect(raw.entries, hasLength(3));
      final checked = await check('--baseline');
      expect(
        checked.exitCode,
        0,
        reason: '${checked.stdout} ${checked.stderr}',
      );
      expect(findings(checked), isEmpty);
    });

    test('rejects --write-baseline before writing either file', () async {
      await expectUsageError(['--write-baseline', 'baseline.json']);
      expect(file('baseline.json').existsSync(), isFalse);
    });

    test('rejects a disabled health score', () async {
      file('off.yaml').writeAsStringSync('rules:\n  project-health: off\n');
      await expectUsageError(['--config', 'off.yaml']);
    });

    test('reports an unwritable destination without damaging it', () async {
      final blocker = file('badges')..writeAsStringSync('keep');
      await expectUsageError([]);
      expect(blocker.readAsStringSync(), 'keep');
    });
  });
}
