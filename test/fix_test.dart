import 'dart:convert';
import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:dallow/src/fix/manifest.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const manifest = 'pubspec.yaml';
  const source = 'lib/fix_fixture.dart';
  const fixture = 'test/fixtures/fix';
  late Directory root;

  Directory temporary() {
    final dir = Directory.systemTemp.createTempSync('dallow_fix_');
    addTearDown(() => dir.deleteSync(recursive: true));
    return dir;
  }

  File file(String name) => File(p.join(root.path, name));
  void write(String name, String content) => file(name)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  setUp(() {
    root = temporary();
    write(manifest, 'name: fix_fixture\nenvironment:\n  sdk: ^3.11.0\n');
  });

  test('preserves comments, whitespace and CRLF in the manifest', () {
    const original =
        'name: demo\r\ndependencies:\r\n'
        '  foo: ^1.0.0  # keep\r\n'
        '  # before\r\n  bar: any\r\n  # after\r\n';
    final patch = manifestPatch(original, {'bar'});
    expect(patch.result, original.replaceFirst('  bar: any\r\n', ''));
  });

  test('a bare carriage return cannot hide a retained dependency', () {
    const original =
        'name: demo\ndependencies:\n'
        '  unused: any\r  needed: any\n'
        '  another: any\n';
    final patch = manifestPatch(original, {'unused'});
    expect(patch.result, original);
  });

  test(
    'a bare carriage return cannot shift a private declaration edit',
    () async {
      const library =
          'int one() => 1;\rint two() => 2;\n'
          'int _unused() => 3;\n'
          'int four() => 4;\n';
      write(source, library);
      final plan = await planFixes(root.path);
      expect(plan.isEmpty, isTrue);
    },
  );

  test(
    'a removed declaration cannot defer a manifest edit to another run',
    () async {
      write(manifest, 'name: demo\ndependencies:\n  unused: any\n');
      write(source, "String _dead() => 'unused';\n");
      final plan = await planFixes(root.path);
      expect(plan.diff, contains('-String _dead'));
      expect(plan.diff, contains('-  unused: any'));
      expect(plan.apply(), isTrue);
      expect((await planFixes(root.path)).isEmpty, isTrue);
    },
  );

  test('leaves complex dependency specifications to manual review', () {
    const original = 'name: demo\ndependencies:\n  foo:\n    path: ../foo\n';
    expect(manifestPatch(original, {'foo'}).isEmpty, isTrue);
  });

  test('leaves YAML anchors and aliases untouched', () {
    const original =
        'name: demo\nversions: &base\n  foo: ^1.0.0\ndependencies: *base\n';
    expect(manifestPatch(original, {'foo'}).isEmpty, isTrue);
  });

  test('preserves endorsed plugins and literal asset packages', () async {
    write(manifest, '''
name: plugin
dependencies:
  plugin_web: ^1.0.0
  theme_assets: any
  font_assets: any
  unused: ^1.0.0  # keep this
flutter:
  plugin:
    platforms:
      web:
        default_package: plugin_web
''');
    write(source, '''
const fonts = "font_assets";
Object icon(dynamic image) => image.asset('a.png', package: 'theme_assets');
''');
    final plan = await planFixes(root.path);
    expect(plan.apply(), isTrue);
    final updated = file(manifest).readAsStringSync();
    expect(updated, contains('  plugin_web: ^1.0.0'));
    expect(updated, contains('  theme_assets: any'));
    expect(updated, contains('  font_assets: any'));
    expect(updated, contains('  # keep this\nflutter:'));
    expect(updated, isNot(contains('unused:')));
    expect((await planFixes(root.path)).isEmpty, isTrue);
  });

  test('retains the base of a federated plugin on successive runs', () {
    const original = 'name: app\ndependencies:\n  foo: any\n  foo_web: any\n';
    expect(manifestPatch(original, {'foo'}).isEmpty, isTrue);
  });

  test('keeps imports hidden by a linked source or directory', () async {
    final other = temporary();
    final linked = File(p.join(other.path, 'imports.dart'))
      ..writeAsStringSync("import 'package:foo/foo.dart';\n");
    const yaml = 'name: demo\ndependencies:\n  foo: any\n';
    write(manifest, yaml);
    final beforeLink = await planFixes(root.path);
    expect(beforeLink.isEmpty, isFalse);
    final link = Link(p.join(root.path, 'linked.dart'))
      ..createSync(linked.path);
    expect(beforeLink.apply(), isFalse);
    expect((await planFixes(root.path)).isEmpty, isTrue);
    link.deleteSync();
    Link(p.join(root.path, 'lib')).createSync(other.path);
    expect((await planFixes(root.path)).isEmpty, isTrue);
    expect(file(manifest).readAsStringSync(), yaml);
  });

  test('respects individual suppressions inside an unused file', () async {
    write(
      source,
      '// dallow-ignore: dead-code\nint _keep() => 1;\n'
      'int _remove() => 2;\n',
    );
    final plan = await planFixes(root.path);
    expect(plan.diff, contains('-int _remove'));
    expect(plan.diff, isNot(contains('-int _keep')));
    write('dallow.yaml', 'rules: {dead-code: off}\n');
    expect((await planFixes(root.path)).isEmpty, isTrue);
  });

  test('preserves neighboring Dart comments and skips embedded ones', () async {
    const original = '''
// Keep the header.
int _remove() => 0;
// Keep the next comment.
int _keep() {
  // Important details.
  return 1;
}
int _alsoKeep() => 3; // Retain this too.
''';
    write(source, original);
    final plan = await planFixes(root.path);
    expect(plan.apply(), isTrue);
    expect(
      file(source).readAsStringSync(),
      original.replaceFirst('int _remove() => 0;\n', ''),
    );
  });

  test(
    'preserves the UTF-8 marker and final comment without a newline',
    () async {
      const yaml = '\ufeffname: demo\ndependencies:\n  foo: any # preserve';
      write(manifest, yaml);
      final plan = await planFixes(root.path);
      expect(plan.apply(), isTrue);
      expect(
        file(manifest).readAsBytesSync(),
        utf8.encode('\ufeffname: demo\ndependencies: {}\n  # preserve'),
      );
    },
  );

  test('an intervening source change cancels a stale plan', () async {
    write(manifest, 'name: demo\ndependencies:\n  foo: any\n');
    write(source, 'int _unused() => 1;\n');
    final plan = await planFixes(root.path);
    expect(plan.isEmpty, isFalse);
    const updated = 'int nowUsed() => 1;\n';
    write(source, updated);
    expect(plan.apply(), isFalse);
    expect(file(source).readAsStringSync(), updated);
    expect(file(manifest).readAsStringSync(), contains('foo: any'));
  });

  test('keeps unresolved, generated, suppressed and referenced code', () async {
    write('lib/src/internal.dart', '''
int publicUnused() => _calledByUnused();
int _calledByUnused() => 2;
// dallow-ignore: dead-code native callback
int _callback() => 1;
@pragma('vm:entry-point')
int _native() => 5;
''');
    write('lib/generated.g.dart', 'int _generated() => 2;\n');
    write('lib/unresolved.dart', "import 'lost.dart';\nint _keep() => 3;\n");
    write('lib/conditional.dart', '''
import 'dart:io' if (dart.library.html) 'package:alternate/widget.dart';
int _leave() => 1;
''');
    write(manifest, 'name: demo\ndependencies:\n  alternate: any\n');
    write(source, '''
const _extra = 5;
class Box {
  int _assigned = 1;
  void setValue() { _assigned = 2; }
}
''');
    final plan = await planFixes(root.path);
    expect(plan.diff, contains('-const _extra = 5;'));
    expect(plan.diff, isNot(contains('-  int _assigned')));
    expect(plan.diff, isNot(contains('internal.dart')));
    expect(plan.diff, isNot(contains('generated.g.dart')));
    expect(plan.diff, isNot(contains('unresolved.dart')));
    expect(plan.diff, isNot(contains('conditional.dart')));
    expect(plan.diff, isNot(contains('pubspec.yaml')));
  });

  test('rejects edits that would introduce an unused import', () async {
    write(
      source,
      "import 'dart:math';\nint _random() => Random().nextInt(3);\n",
    );
    expect((await planFixes(root.path)).isEmpty, isTrue);
  });

  test(
    'fix previews, applies, passes dart analyze and is idempotent',
    () async {
      final cli = p.join(temporary().path, 'dallow.dill');
      final dart = Platform.resolvedExecutable;
      final build = await Process.run(dart, [
        'compile',
        'kernel',
        'bin/dallow.dart',
        '-o',
        cli,
      ]);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');
      final originals = {
        for (final path in [manifest, source])
          path: File(p.join(fixture, path)).readAsStringSync(),
      }..forEach(write);
      final preview = [cli, 'fix', root.path, '--dry-run'];
      final dry = await Process.run(dart, preview);
      expect(dry.exitCode, 0, reason: '${dry.stderr}');
      expect(dry.stdout, contains('--- a/$source\n+++ b/$source\n@@'));
      expect(dry.stdout, contains('-int _dead()'));
      expect(dry.stdout, contains('-int _helper()'));
      expect(dry.stdout, contains('-  int _unused()'));
      expect(dry.stdout, contains('-  collection:'));
      for (final entry in originals.entries) {
        expect(file(entry.key).readAsStringSync(), entry.value);
      }
      final apply = await Process.run(dart, [cli, 'fix', root.path]);
      expect(apply.exitCode, 0, reason: '${apply.stderr}');
      expect(file(manifest).readAsStringSync(), '''
name: fix_fixture
publish_to: none
environment:
  sdk: ^3.11.0
dependencies: {}  # keep this comment
  # above
  # remember why
  # below
dev_dependencies:
  test: ^1.25.0
''');
      expect(file(source).readAsStringSync(), contains('int _used() => 1;'));
      final check = await Process.run(dart, ['analyze', root.path]);
      expect(check.exitCode, 0, reason: '${check.stdout}\n${check.stderr}');
      final again = await Process.run(dart, preview);
      expect(again.exitCode, 0);
      expect(again.stdout, 'Nothing to fix.\n');
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
