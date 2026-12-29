import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

/// Line edits preserve untouched text verbatim, including CRLF and EOF.
class LinePatch {
  LinePatch(this.path, this.original)
    : lines = _line.allMatches(original).map((m) => m[0]!).toList();

  static final _line = RegExp(r'[^\n]*\n|[^\n]+$');
  static final _bareCr = RegExp(r'\r(?!\n)');
  static const _context = 3;

  // The YAML scanner also treats a lone CR as a line break. Our line
  // edits and unified diffs require LF or CRLF to agree on line numbers.
  static bool supports(String source) => !_bareCr.hasMatch(source);

  // Dart's UTF-8 decoder strips a leading BOM. Keep it in the original
  // snapshot so stale-plan checks and replacement files preserve it.
  static String read(File file) {
    final bytes = file.readAsBytesSync();
    final content = utf8.decode(bytes);
    if (bytes case [0xef, 0xbb, 0xbf, ...]) return '\ufeff$content';
    return content;
  }

  final String path;
  final String original;
  final List<String> lines;
  final _edits = <int, String>{};

  bool get isEmpty => _edits.isEmpty;

  void replace(int line, [String replacement = '']) =>
      _edits[line] = replacement;

  String get result => [
    for (var i = 0; i < lines.length; i++) _edits[i] ?? lines[i],
  ].join();

  /// Unified diff hunks with three lines of surrounding context.
  String diff() {
    final name = p.split(path).join('/');
    final output = StringBuffer('--- a/$name\n+++ b/$name\n');
    final edits = _edits.keys.toList()..sort();
    var removed = 0;
    var i = 0;
    while (i < edits.length) {
      final start = math.max(0, edits[i] - _context);
      var end = edits[i++] + _context + 1;
      while (i < edits.length && edits[i] <= end + _context) {
        end = edits[i++] + _context + 1;
      }
      end = math.min(end, lines.length);
      final count = end - start;
      final body = StringBuffer();
      final deleted = _hunk(body, start, end);
      final next = count - deleted;
      final first = start - removed + (next == 0 ? 0 : 1);
      output
        ..writeln('@@ -${start + 1},$count +$first,$next @@')
        ..write(body);
      removed += deleted;
    }
    return output.toString();
  }

  int _hunk(StringBuffer out, int start, int end) {
    var deleted = 0;
    for (var i = start; i < end; i++) {
      final replacement = _edits[i];
      _emit(out, replacement == null ? ' ' : '-', lines[i]);
      if (replacement == null) continue;
      if (replacement.isEmpty) {
        deleted++;
      } else {
        _emit(out, '+', replacement);
      }
    }
    return deleted;
  }

  void _emit(StringBuffer out, String marker, String line) {
    out.write('$marker$line');
    if (!line.endsWith('\n')) out.writeln('\n\\ No newline at end of file');
  }

  /// Stage the complete replacement beside the original, retaining its mode.
  /// Recheck the original immediately before replacing it.
  bool apply(String root) {
    final file = File(p.join(root, path));
    final temp = file.parent.createTempSync('.dallow-');
    try {
      final next = file.copySync(p.join(temp.path, 'next'))
        ..writeAsStringSync(result);
      if (file.resolveSymbolicLinksSync() != file.path ||
          read(file) != original) {
        return false;
      }
      next.renameSync(file.path);
      return true;
    } finally {
      temp.deleteSync(recursive: true);
    }
  }
}
