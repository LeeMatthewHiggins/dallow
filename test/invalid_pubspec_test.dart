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
