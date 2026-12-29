import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:test/test.dart';

/// Keeps the agent-facing documents in step with the CLI: a flag, command or
/// finding kind added to dallow must also reach the skill.
void main() {
  const skillPath = 'skills/dallow/SKILL.md';
  const agentsPath = 'AGENTS.md';
  const commands = [
    'analyze',
    'init',
    'config',
    'fix',
    'dead-code',
    'deps',
    'circular',
    'boundaries',
    'duplication',
    'complexity',
  ];
  const exitCodes = ['0', '1', '64', '69', '70', '78'];
  final longFlag = RegExp('--([a-z][a-z-]+)');

  late String skill;
  late String agents;

  setUpAll(() {
    skill = File(skillPath).readAsStringSync();
    agents = File(agentsPath).readAsStringSync();
  });

  group('the dallow skill', () {
    test('has a name and a description in its front matter', () {
      expect(skill, startsWith('---\nname: dallow\ndescription: '));
    });

    test('documents every finding kind', () {
      for (final kind in CheckKind.values) {
        expect(skill, contains('`${kind.id}`'), reason: kind.id);
      }
    });

    test('documents every command', () {
      for (final command in commands) {
        expect(skill, contains('dallow $command'), reason: command);
      }
    });

    test('documents every exit code', () {
      for (final code in exitCodes) {
        expect(skill, contains('| `$code` |'), reason: 'exit code $code');
      }
    });

    for (final command in ['analyze', 'complexity']) {
      test(
        'documents every flag the $command command accepts',
        () async {
          final help = await Process.run(
            Platform.resolvedExecutable,
            ['run', 'bin/dallow.dart', command, '--help'],
          );
          expect(help.exitCode, 0, reason: '${help.stderr}');
          final flags =
              longFlag
                  .allMatches('${help.stdout}')
                  .map((match) => match.group(1)!)
                  .toSet()
                ..remove('help');

          expect(flags, isNotEmpty);
          for (final flag in flags) {
            expect(skill, contains('`--$flag`'), reason: '--$flag');
          }
          for (final path in ['README.md', 'tool/TOOL.md']) {
            final doc = File(path).readAsStringSync();
            for (final flag in flags) {
              expect(doc, contains('--$flag'), reason: '$path lacks --$flag');
            }
          }
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }

    test('shows the JSON fields a finding carries', () {
      const sample = Finding(
        kind: CheckKind.deadCode,
        severity: Severity.warning,
        message: 'm',
        file: 'f',
        line: 1,
        symbol: 's',
        package: 'p',
      );

      for (final field in sample.toJson().keys) {
        expect(skill, contains(field), reason: field);
      }
    });
  });

  group('AGENTS.md', () {
    test('points at the skill', () {
      expect(agents, contains(skillPath));
    });

    test('links only to files that exist', () {
      final links = RegExp(r'\]\(([^)#]+)\)').allMatches(agents);

      expect(links, isNotEmpty);
      for (final link in links) {
        final target = link.group(1)!;
        expect(File(target).existsSync(), isTrue, reason: target);
      }
    });

    test('lists only paths that exist', () {
      final paths = RegExp(
        r'^\| `([^`]+)` \|',
        multiLine: true,
      ).allMatches(agents).map((match) => match.group(1)!);

      expect(paths, isNotEmpty);
      for (final path in paths) {
        final exists = File(path).existsSync() || Directory(path).existsSync();
        expect(exists, isTrue, reason: path);
      }
    });
  });
}
