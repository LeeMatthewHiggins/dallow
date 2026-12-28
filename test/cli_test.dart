import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('dallow_cli_'));
  tearDown(() => root.deleteSync(recursive: true));

  File file(String name) =>
      File(p.join(root.path, name))..createSync(recursive: true);

  test(
    'unexpected analysis errors produce one diagnostic and JSON',
    () async {
      file('pubspec.yaml').writeAsStringSync('name: broken');
      // An invalid UTF-8 source file forces a read error during analysis.
      file('lib/broken.dart').writeAsBytesSync([0xff]);
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/dallow.dart',
        'analyze',
        root.path,
        '--format',
        'json',
        '--fail-on',
        'never',
      ]);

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
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
