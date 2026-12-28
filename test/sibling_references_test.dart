import 'dart:io';

import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late String root;
  const core = 'packages/core';
  const checks = {Check.deadCode, Check.complexity};

  setUpAll(() async {
    // Isolate pub's lockfile and package config from repository-wide tools.
    root = _copyWorkspace();
    // Give the analyzer real package: URIs without relying on network access.
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['pub', 'get', '--offline'],
      workingDirectory: root,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  test('single-package analysis cannot see a sibling caller', () async {
    final results = await analyze(p.join(root, core), checks: checks);
    final unused = results.where((f) => f.kind == CheckKind.unusedFile);
    expect(unused.map((f) => f.file), contains('lib/src/only.dart'));
  });

  for (final reverse in [false, true]) {
    test(
      'resolves sibling uses with consumer ${reverse ? "first" : "last"}',
      () async {
        final discovery = discoverWorkspace(root);
        final members = discovery.packageRoots;
        final results = await analyzeWorkspace(
          root,
          checks: checks,
          discovery: reverse
              ? WorkspaceDiscovery(
                  discovery.strategy,
                  members.reversed.toList(),
                )
              : discovery,
        );
        final warnings = results.where((f) => f.severity == Severity.warning);
        expect(warnings.every((f) => f.package == core), isTrue);
        expect(
          warnings.map((f) => f.symbol),
          unorderedEquals([
            'unreferenced',
            'Wrapper.unused',
            'Hidden',
            'unusedPlatform',
            'unusedPlatform',
          ]),
        );
        expect(
          warnings
              .where((f) => f.symbol == 'unusedPlatform')
              .map((f) => f.file),
          unorderedEquals(['lib/src/stub.dart', 'lib/src/io.dart']),
        );
        final health = results.singleWhere(
          (f) => f.package == core && f.kind == CheckKind.projectHealth,
        );
        expect(health.message, contains('5.0 weighted findings'));
      },
    );
  }
}

String _copyWorkspace() {
  final fixture = Directory(p.join('test', 'fixtures', 'siblings'));
  final temp = Directory.systemTemp.createTempSync('dallow_siblings_');
  addTearDown(() => temp.deleteSync(recursive: true));
  final sources = fixture.listSync(recursive: true).whereType<File>();
  for (final source in sources) {
    if (p.basename(source.path) != 'pubspec.yaml' &&
        !source.path.endsWith('.dart')) {
      continue;
    }
    final relative = p.relative(source.path, from: fixture.path);
    final target = File(p.join(temp.path, relative));
    target.parent.createSync(recursive: true);
    source.copySync(target.path);
  }
  return temp.resolveSymbolicLinksSync();
}
