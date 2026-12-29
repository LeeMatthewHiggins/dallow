import 'dart:convert';
import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  void write(String package, String manifest) {
    File(p.join(root.path, package, 'pubspec.yaml'))
      ..createSync(recursive: true)
      ..writeAsStringSync(manifest);
  }

  setUp(() => root = Directory.systemTemp.createTempSync('bad_manifest_'));
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'invalid UTF-8 at the root and in a member leaves healthy results intact',
    () async {
      for (final directory in ['.', 'bad']) {
        File(p.join(root.path, directory, 'pubspec.yaml'))
          ..createSync(recursive: true)
          ..writeAsBytesSync([
            ...utf8.encode('name: bad\ndescription: '),
            0xff,
          ]);
      }
      write('valid', 'name: valid\ndependencies:\n  path: any\n');

      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/dallow.dart',
        'analyze',
        '-r',
        root.path,
        '--format',
        'json',
      ]);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(result.stderr, isNot(contains('Unhandled exception')));
      expect(result.stderr, isNot(contains('#0')));
      final report =
          jsonDecode(result.stdout as String) as Map<String, Object?>;
      final findings = (report['findings']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final errors = findings.where((f) => f['kind'] == 'unparseable-pubspec');
      expect(errors.map((f) => f['package']), ['.', 'bad']);
      for (final error in errors) {
        expect(error['message'], contains('Invalid UTF-8'));
        expect(error['severity'], 'error');
      }
      final unused = findings.singleWhere(
        (f) => f['kind'] == 'unused-dependency',
      );
      expect(unused['package'], 'valid');
      expect(unused['symbol'], 'path');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('an invalid member does not prevent analysis of its siblings', () async {
    write('bad', 'name: bad\ndescription: has: colon\n');
    write('missing_name', 'description: missing name\n');
    write('valid', 'name: valid\ndependencies:\n  path: any\n');
    File(
      p.join(root.path, 'bad', 'app.dart'),
    ).writeAsStringSync("import 'absent.dart';");

    final findings = await analyzeWorkspace(root.path);
    final errors = findings.where(
      (f) => f.kind == CheckKind.unparseablePubspec,
    );
    expect(errors.map((f) => f.package), ['bad', 'missing_name']);
    expect(errors.first.file, 'pubspec.yaml');
    expect(errors.first.line, 2);
    expect(errors.first.message, contains('Mapping values'));
    expect(errors.last.message, contains('name'));
    expect(errors.every((f) => f.severity == Severity.error), isTrue);
    expect(exitCodeFor(findings, failOn: FailOn.error), 1);
    expect(findings.last.package, 'valid');
    expect(findings.last.kind, CheckKind.projectHealth);
    expect(
      findings.where((f) => f.kind == CheckKind.unusedDependency).single.symbol,
      'path',
    );
  });

  test(
    'nested discovery reports a malformed root and still scans members',
    () async {
      write('.', 'name: [');
      write('child', 'name: valid\ndependencies:\n  path: any\n');

      final findings = await analyzeWorkspace(
        root.path,
        checks: {Check.dependencies},
        config: DallowConfig.parse('rules:\n  unparseable-pubspec: warning'),
      );

      expect(findings.map((f) => f.package), ['.', 'child']);
      expect(findings.first.kind, CheckKind.unparseablePubspec);
      expect(exitCodeFor(findings, failOn: FailOn.error), 0);
    },
  );
}
