import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final dart = Platform.resolvedExecutable;
  late Directory build;
  late Directory root;
  late String cli;

  setUpAll(() async {
    build = Directory.systemTemp.createTempSync('dallow_config_cli_');
    cli = p.join(build.path, 'dallow.dill');
    final result = await Process.run(dart, [
      'compile',
      'kernel',
      'bin/dallow.dart',
      '-o',
      cli,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
  tearDownAll(() => build.deleteSync(recursive: true));

  File write(String path, String content) => File(p.join(root.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  setUp(() {
    root = Directory.systemTemp.createTempSync('dallow_config_');
    write('pubspec.yaml', 'name: sample\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<String> run(List<String> args, {int code = 0}) async {
    final result = await Process.run(
      dart,
      [cli, ...args],
      workingDirectory: root.path,
    );
    expect(result.exitCode, code, reason: '${result.stdout}\n${result.stderr}');
    if (code == 0) return result.stdout as String;
    expect(result.stdout, isEmpty);
    return result.stderr as String;
  }

  test(
    'init creates a valid starter and never replaces existing text',
    () async {
      await run(['init']);
      final file = File(p.join(root.path, DallowConfig.fileName));
      final starter = file.readAsStringSync();
      expect(starter, startsWith('#'));
      final defaults = DallowConfig.parse(starter);
      expect(defaults.failOn, FailOn.error);
      expect(defaults.maxComplexity, defaultMaxComplexity);
      expect(defaults.maxCognitive, defaultMaxCognitive);
      expect(defaults.minBlockSize, defaultDuplicateBlockSize);
      expect(defaults.minLines, defaultDuplicateLines);
      expect(defaults.duplicationThreshold, isNull);
      const edited = 'fail-on: warning\n';
      file.writeAsStringSync(edited);
      expect(await run(['init', '.'], code: 64), contains('already exists'));
      expect(file.readAsStringSync(), edited);
    },
  );

  test('config prints defaults without creating a file', () async {
    final text = await run(['config']);
    expect(text, contains('# Source: built-in defaults'));
    expect(DallowConfig.parse(text).maxCognitive, defaultMaxCognitive);
    expect(File(p.join(root.path, 'dallow.yaml')).existsSync(), isFalse);
  });

  test(
    'config shows the package file, explicit file and CLI overrides',
    () async {
      write('dallow.yaml', 'fail-on: warning\n');
      final local = await run(['config', '.']);
      expect(local, contains('dallow.yaml'));
      expect(DallowConfig.parse(local).failOn, FailOn.warning);
      write('custom.yaml', '''
exclude: ["lib/foo/**", "*.temp.dart"]
entry: ["lib/main.dart"]
dead-code:
  used-annotations: [RoutePage]
overrides:
  - files: ["lib/src/**"]
    rules: {dead-code: info}
boundaries:
  zones: {ui: ["lib/ui/**"], domain: ["lib/domain/**"]}
  rules: {ui: [domain], domain: []}
generated:
  patterns: ["*.gql.dart"]
rules:
  dead-code: off
dependencies:
  ignore: [custom_tool]
duplication:
  threshold: 12
  exclude: ["lib/data/**"]
complexity:
  max-cognitive: 30
''');
      final text = await run([
        'config',
        '--config',
        'custom.yaml',
        '--max-complexity',
        '7',
        '--max-cognitive',
        '11',
        '--max-cycle-size',
        '3',
        '--include-generated',
        '--include-tests',
        '--min-lines',
        '8',
        '--min-block-size',
        '60',
        '--threshold',
        '4.5',
        '--fail-on',
        'never',
      ]);
      expect(text, contains('custom.yaml'));
      expect(text, contains('--max-cognitive'));
      expect(text, isNot(contains('dallow.yaml')));
      final config = DallowConfig.parse(text);
      expect(config.failOn, FailOn.never);
      expect(config.rules, {CheckKind.deadCode: RuleLevel.off});
      expect(config.entry, ['lib/main.dart']);
      expect(config.usedAnnotations, {'RoutePage'});
      expect(config.overrides.single.rules[CheckKind.deadCode], RuleLevel.info);
      expect(config.boundaries!.rules['ui'], {'domain'});
      expect(config.ignoredDependencies, {'custom_tool'});
      expect(config.exclude, ['lib/foo/**', '*.temp.dart']);
      expect(config.generatedPatterns, ['*.gql.dart']);
      expect(config.duplicationExclude, ['lib/data/**']);
      expect(config.reportGenerated, isTrue);
      expect(config.duplicationIncludesTests, isTrue);
      expect(config.minLines, 8);
      expect(config.minBlockSize, 60);
      expect(config.maxCycleSize, 3);
      expect(config.maxComplexity, 7);
      expect(config.maxCognitive, 11);
      expect(config.duplicationThreshold, 4.5);
    },
  );

  test('pub workspace fallback and member settings match analysis', () async {
    write('pubspec.yaml', 'name: sample\nworkspace: [a, b]\n');
    write('dallow.yaml', '''
fail-on: warning
complexity:
  max-complexity: 14
duplication:
  threshold: 4
''');
    write('a/pubspec.yaml', 'name: a\ndependencies:\n  unused: any\n');
    write('b/pubspec.yaml', 'name: b\n');
    write('b/dallow.yaml', '''
fail-on: never
complexity:
  max-complexity: 22
duplication:
  threshold: 10
''');
    final inherited = await run(['config', 'a']);
    expect(inherited, contains('dallow.yaml'));
    expect(DallowConfig.parse(inherited).maxComplexity, 14);
    final check = await Process.run(
      dart,
      [cli, 'deps', 'a'],
      workingDirectory: root.path,
    );
    expect(check.exitCode, 1, reason: 'Workspace fail-on applies to a');
    final member = await run(['config', 'b']);
    expect(member, contains(p.join('b', 'dallow.yaml')));
    expect(DallowConfig.parse(member).duplicationThreshold, 10);
    final recursive = await run(['config', '-r']);
    final selected = await run(['config', '--workspace', 'b']);
    expect(DallowConfig.parse(selected).maxComplexity, 22);
    expect(selected, contains('# Package: b'));
    final docs = recursive.split('---\n');
    expect(docs, hasLength(2));
    expect(DallowConfig.parse(docs.first).maxComplexity, 14);
    final b = DallowConfig.parse(docs.last);
    expect(b.maxComplexity, 22);
    expect(b.failOn, FailOn.warning);
    expect(b.duplicationThreshold, 4);
    expect(docs.last, contains('# Workspace fail-on and threshold:'));
  });

  test('a workspace gate can change a direct member check exit code', () async {
    write('pubspec.yaml', 'name: sample\nworkspace: [a, b]\n');
    write('a/pubspec.yaml', 'name: a\n');
    write('b/pubspec.yaml', 'name: b\n');
    write('a/lib/a.dart', 'int _unused() => 42;\n');
    const check = ['dead-code', 'a'];
    final warning = await run(check);
    expect(warning, contains('a.dart'));

    write('dallow.yaml', 'fail-on: info\n');
    final inherited = await Process.run(
      dart,
      [cli, ...check],
      workingDirectory: root.path,
    );
    expect(inherited.stdout, warning);
    expect(inherited.exitCode, 1);
    expect(await run([...check, '--fail-on', 'error']), warning);
  });

  test('melos fallback respects ignored and unrelated packages', () async {
    write('melos.yaml', 'packages: [packages/*]\nignore: [packages/b]\n');
    write('dallow.yaml', 'fail-on: info\n');
    for (final member in ['packages/a', 'packages/b', 'outside']) {
      write('$member/pubspec.yaml', 'name: sample_member\n');
    }
    final a = await run(['config', 'packages/a']);
    expect(DallowConfig.parse(a).failOn, FailOn.info);
    for (final member in ['packages/b', 'outside']) {
      final text = await run(['config', member]);
      expect(text, contains('built-in defaults'));
    }
  });

  test('changing an inherited config invalidates a fix plan', () async {
    write('pubspec.yaml', 'name: sample\nworkspace: [member]\n');
    write('member/pubspec.yaml', 'name: member\n');
    final source = write('member/lib/member.dart', 'int _unused() => 1;\n');
    final config = write('dallow.yaml', 'fail-on: info\n');
    final plan = await planFixes(p.join(root.path, 'member'));
    expect(plan.isEmpty, isFalse);
    config.writeAsStringSync('rules:\n  dead-code: off\n');
    expect(plan.apply(), isFalse);
    expect(source.readAsStringSync(), contains('_unused'));
  });

  test('invalid flags and files fail without partial output', () async {
    expect(
      await run(['config', '--threshold', '101'], code: 64),
      contains('--threshold'),
    );
    expect(
      await run(['config', '-c', 'missing'], code: 64),
      contains('missing'),
    );
    write('dallow.yaml', 'misspelled: true');
    expect(await run(['config'], code: 64), contains('misspelled'));
  });
}
