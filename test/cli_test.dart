@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Directory build;
  late String cli;

  setUpAll(() async {
    build = Directory.systemTemp.createTempSync('dallow_kernel_');
    cli = p.join(build.path, 'dallow.dill');
    final result = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      'bin/dallow.dart',
      '-o',
      cli,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
  tearDownAll(() => build.deleteSync(recursive: true));

  Future<ProcessResult> run(String command, List<String> flags) =>
      Process.run(Platform.resolvedExecutable, [
        cli,
        command,
        root.path,
        '--format',
        'json',
        ...flags,
      ]);

  Future<void> git(List<String> arguments) async {
    final result = await Process.run('git', ['-C', root.path, ...arguments]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  Future<void> commit(String message) async {
    await git(['add', '.']);
    await git(['-c', 'commit.gpgsign=false', 'commit', '-qm', message]);
  }

  Future<void> initRepository() async {
    await git(['init', '-q']);
    await git(['config', 'user.name', 'Test']);
    await git(['config', 'user.email', 'test@example.org']);
  }

  setUp(() => root = Directory.systemTemp.createTempSync('dallow_cli_'));
  tearDown(() => root.deleteSync(recursive: true));

  File file(String name) =>
      File(p.join(root.path, name))..createSync(recursive: true);

  test(
    'hotspots rank whole files, break ties by path and respect limits',
    () async {
      await initRepository();
      file('app/pubspec.yaml').writeAsStringSync('name: app');
      final active = file('app/lib/changing file.dart')
        ..writeAsStringSync('void one() {}');
      file('app/lib/b.dart').writeAsStringSync('bool b(bool a) => a ? a : !a;');
      file('app/lib/a.dart').writeAsStringSync('bool a(bool b) => b ? b : !b;');
      file('app/lib/ignore.g.dart').writeAsStringSync(
        'void a() {} void b() {} void c() {} void d() {} void e() {}',
      );
      await commit('base');
      active.writeAsStringSync('void one() {} void two() {}');
      await commit('update');

      final result = await run('complexity', [
        '--hotspots',
        '--top',
        '2',
        '--since',
        '2000-01-01',
        '-r',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final report =
          jsonDecode(result.stdout as String) as Map<String, Object?>;
      expect(report['hotspots'], [
        {
          'file': 'app/lib/changing file.dart',
          'commits': 2,
          'complexity': 2,
          'score': 4,
        },
        {'file': 'app/lib/a.dart', 'commits': 1, 'complexity': 2, 'score': 2},
      ]);
      expect(report['findings'], hasLength(1));

      final package = p.join(root.path, 'app');
      final hotspots = await Hotspots.fromGit(package, minCommits: 2);
      await analyze(package, checks: {Check.complexity}, hotspots: hotspots);
      expect(hotspots.ranked.single.file, 'lib/changing file.dart');
      final future = await Hotspots.fromGit(package, since: '2099-01-01');
      await analyze(package, checks: {Check.complexity}, hotspots: future);
      expect(future.ranked, isEmpty);
    },
  );

  test('hotspots give a clear error outside a repository', () async {
    final result = await run('complexity', ['--hotspots']);
    expect(result.exitCode, 64);
    expect(result.stderr, contains('Git work tree'));
    expect(result.stderr, contains(root.path));
    expect(result.stderr, isNot(contains('Unhandled exception')));
  });

  test('hotspot arguments are validated before analysis', () async {
    for (final flags in [
      ['--hotspots', '--top', '0'],
      ['--hotspots', '--min-commits', '-1'],
      ['--since', 'yesterday'],
    ]) {
      final result = await run('complexity', flags);
      expect(result.exitCode, 64);
      expect(
        result.stderr,
        contains(flags.firstWhere((s) => s != '--hotspots')),
      );
    }
  });

  test('an invalid baseline field is a usage error', () async {
    file('pubspec.yaml').writeAsStringSync('name: app');
    final baseline = file('baseline.json')
      ..writeAsStringSync(
        '{"version":1,"findings":[{"fingerprint":"abc","kind":7}]}',
      );

    final result = await run('deps', ['--baseline', baseline.path]);

    expect(result.exitCode, 64, reason: '${result.stderr}');
    expect(result.stderr, contains('findings[0].kind'));
    expect(result.stdout, isEmpty);
  });

  test('an empty workspace filter lists available packages', () async {
    file('one/pubspec.yaml').writeAsStringSync('name: first');
    file('two/pubspec.yaml').writeAsStringSync('name: second');
    final result = await run('deps', ['--workspace', 'absent']);
    expect(result.exitCode, 64);
    expect(result.stderr, contains('first (one)'));
    expect(result.stderr, contains('second (two)'));
  });

  test('a malformed member remains selectable by path', () async {
    file('broken/pubspec.yaml').writeAsBytesSync([0xff]);
    file('valid/pubspec.yaml').writeAsStringSync('name: healthy');
    final result = await run('duplication', ['--workspace', 'broken']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stderr, contains('Scanning 1 package'));
  });

  test(
    'docs-only changes yield an empty report and leave baselines intact',
    () async {
      await initRepository();
      file(
        'pubspec.yaml',
      ).writeAsStringSync('name: root\nworkspace: [one, two]');
      for (final member in ['one', 'two']) {
        file('$member/pubspec.yaml').writeAsStringSync('name: $member');
      }
      await commit('base');
      file('README.md');
      await commit('docs');

      const flags = ['--changed-workspaces', 'HEAD~1', '--fail-on', 'info'];
      final result = await run('analyze', flags);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, contains('No changed packages since HEAD~1.'));
      final report =
          jsonDecode(result.stdout as String) as Map<String, Object?>;
      expect(report['findings'], isEmpty);
      expect(report['summary'], {
        'total': 0,
        'error': 0,
        'warning': 0,
        'info': 0,
      });

      final baseline = file('baseline.json')..writeAsStringSync('keep');
      final saved = await run('analyze', [
        ...flags,
        '--write-baseline',
        baseline.path,
      ]);
      expect(saved.exitCode, 0, reason: '${saved.stderr}');
      expect(baseline.readAsStringSync(), 'keep');
    },
  );

  test(
    'selects changed members before analysis and composes with the gate',
    () async {
      await initRepository();
      for (final name in ['first', 'second', 'third']) {
        file(
          'pkg/$name/pubspec.yaml',
        ).writeAsStringSync('name: ${name}_pkg\ndependencies:\n  path: any');
      }
      // Only the changed and selected package has a valid configuration.
      file('pkg/second/dallow.yaml').writeAsStringSync('bad: true');
      file('pkg/third/dallow.yaml').writeAsStringSync('bad: true');
      final deleted = file('pkg/first/café.txt');
      await commit('base');
      deleted.deleteSync();
      file('pkg/second/README.md');
      await commit('changes');

      final baseline = p.join(root.path, 'accepted.json');
      final saved = await run('deps', [
        '--workspace',
        'first_pkg',
        '--write-baseline',
        baseline,
      ]);
      expect(saved.exitCode, 0, reason: '${saved.stderr}');
      final result = await run('deps', [
        '-r',
        '--workspace',
        'pkg/*',
        '--workspace',
        '!second_pkg',
        '--changed-workspaces',
        'HEAD~1',
        '--changed-since',
        'HEAD~1',
        '--baseline',
        baseline,
        '--fail-on',
        'warning',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, contains('Scanning 1 package'));
      final report =
          jsonDecode(result.stdout as String) as Map<String, Object?>;
      expect(report['findings'], isEmpty);
    },
  );

  test(
    'unexpected analysis errors produce one diagnostic and JSON',
    () async {
      file('pubspec.yaml').writeAsStringSync('name: broken');
      // An invalid UTF-8 source file forces a read error during analysis.
      file('lib/broken.dart').writeAsBytesSync([0xff]);
      final result = await run('analyze', ['--fail-on', 'never']);

      expect(result.exitCode, 70, reason: '${result.stderr}');
      final diagnostic = const LineSplitter()
          .convert(result.stderr as String)
          .single;
      expect(diagnostic, contains(root.path));
      expect(diagnostic, contains('broken.dart'));
      expect(jsonDecode(result.stdout as String), {
        'error': {'code': 70, 'path': root.path, 'message': diagnostic},
      });
    },
  );
}
