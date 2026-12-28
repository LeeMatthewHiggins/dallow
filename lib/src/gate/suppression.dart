import 'package:analyzer/dart/ast/token.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/gate/finding_filter.dart';
import 'package:dallow/src/util/dart_files.dart';
import 'package:path/path.dart' as p;

/// The comment marker that introduces an inline suppression directive.
///
/// `// dallow-ignore` on a finding's line — or on the line directly above it —
/// suppresses that finding before the gate, so it neither prints nor affects
/// the exit code. Scope it to a single check with
/// `// dallow-ignore: <check-kind>` (a comma-separated list is allowed); an
/// unscoped directive suppresses every kind on its target line.
const ignoreMarker = 'dallow-ignore';

/// A line, file or range suppression from a source comment.
class IgnoreDirective {
  IgnoreDirective({
    required this.file,
    required this.line,
    required this.kinds,
    this.wholeFile = false,
    this.endLine,
  });

  /// Package-relative path (normalised) of the file the comment lives in,
  /// matching the form a [Finding.file] uses.
  final String file;

  /// 1-based line the comment sits on.
  final int line;

  /// The check kinds this directive suppresses, or `null` for an unscoped
  /// directive that suppresses every kind. A non-null **empty** set is a
  /// scoped directive whose named kinds were all unrecognised — it matches
  /// nothing (and so will surface as an unused ignore).
  final Set<CheckKind>? kinds;

  /// Whole-file directives also cover findings without a line number.
  final bool wholeFile;

  /// The closing marker's line for a range. An unmatched range ends before
  /// it begins, so it cannot inadvertently silence the rest of the file.
  final int? endLine;

  /// Whether this directive suppresses [finding].
  bool suppresses(Finding finding) {
    final findingLine = finding.line;
    final findingFile = finding.file;
    if (findingFile == null || p.normalize(findingFile) != file) return false;
    if (wholeFile) return kinds?.contains(finding.kind) ?? true;
    if (findingLine == null || findingLine < line) return false;
    if (findingLine > (endLine ?? line + 1)) return false;
    return kinds?.contains(finding.kind) ?? true;
  }
}

/// The directives discovered in a package, and the keep/drop filter they form.
///
/// [apply] is a [FindingFilter]: it drops every suppressed finding and records
/// which directives matched, so [unused] / [unusedFindings] can report the
/// directives that suppressed nothing.
class Suppressions {
  Suppressions(this.directives);

  /// Every directive parsed from the package, in file/line order.
  final List<IgnoreDirective> directives;

  final Set<IgnoreDirective> _used = {};

  bool get isEmpty => directives.isEmpty;

  /// Drops the findings suppressed by any directive, keeping the rest in order.
  /// Run this against the *raw* findings (before `--changed-since`/`--baseline`)
  /// so that [unused] reflects directives that genuinely matched nothing.
  List<Finding> apply(List<Finding> findings) {
    final survivors = <Finding>[];
    for (final finding in findings) {
      final match = directives.firstWhereOrNull((d) => d.suppresses(finding));
      if (match == null) {
        survivors.add(finding);
      } else {
        _used.add(match);
      }
    }
    return survivors;
  }

  /// Directives that suppressed nothing in the most recent [apply]. A stale
  /// `dallow-ignore` left behind after the finding it silenced was fixed.
  List<IgnoreDirective> get unused => [
    for (final d in directives)
      if (!_used.contains(d)) d,
  ];

  /// [unused] rendered as info-level `unused-ignore` findings, so a stale
  /// suppression can itself be surfaced (and, under `--fail-on info`, gated).
  List<Finding> get unusedFindings => [
    for (final d in unused)
      Finding(
        kind: CheckKind.unusedIgnore,
        severity: Severity.info,
        message: _unusedMessage(d),
        file: d.file,
        line: d.line,
      ),
  ];

  static String _unusedMessage(IgnoreDirective d) {
    final kinds = d.kinds;
    final String scope;
    if (kinds == null) {
      scope = '';
    } else if (kinds.isEmpty) {
      scope = ' for an unrecognised check';
    } else {
      scope = ' for ${kinds.map((k) => k.id).join(', ')}';
    }
    return "Unused 'dallow-ignore' directive$scope; it suppressed no finding.";
  }
}

/// A [FindingFilter] over [suppressions] (its [Suppressions.apply]). Provided
/// for symmetry with `baselineFilter`/`changedSinceFilter`; callers that also
/// want [Suppressions.unused] should hold the instance and pass `.apply`.
FindingFilter suppressionFilter(Suppressions suppressions) =>
    suppressions.apply;

/// Scans a package's Dart sources for [ignoreMarker] directives, using the
/// analyzer's own comment tokens rather than a blind whole-file regex.
class SuppressionScanner {
  const SuppressionScanner();

  /// Parses every `dallow-ignore` directive under [rootPath]. [rootPath] may be
  /// a directory (the package) or a single `.dart` file.
  /// [resolvedFiles] also covers members the analyzer included when a
  /// workspace root was analysed as one directory.
  Suppressions scan(
    String rootPath, {
    Iterable<String> resolvedFiles = const [],
  }) {
    final sourceRoot = sourceRootOf(rootPath);
    final directives = <IgnoreDirective>[];
    final paths = {...dartFilesAt(rootPath), ...resolvedFiles}.toList()..sort();
    for (final path in paths) {
      final relative = p.normalize(p.relative(path, from: sourceRoot));
      directives.addAll(_scanFile(path, relative));
    }
    return Suppressions(directives);
  }

  List<IgnoreDirective> _scanFile(String path, String relative) {
    final parsed = parseDartFile(path);

    final directives = <IgnoreDirective>[];
    final starts = <int>[];
    for (final comment in _comments(parsed.unit.beginToken)) {
      final body = _commentBody(comment.lexeme).trim();
      final match = _marker.firstMatch(body);
      if (match == null) continue;
      final line = parsed.lineInfo.getLocation(comment.offset).lineNumber;
      final suffix = match.group(1);
      if (suffix == '-end') {
        if (starts.isEmpty) {
          // Keep a non-matching directive so unused-ignore reports the
          // orphan marker without hiding anything on the following line.
          directives.add(
            IgnoreDirective(
              file: relative,
              line: line,
              kinds: null,
              endLine: line - 1,
            ),
          );
          continue;
        }
        final index = starts.removeLast();
        final start = directives[index];
        directives[index] = IgnoreDirective(
          file: relative,
          line: start.line,
          kinds: start.kinds,
          endLine: line,
        );
        continue;
      }
      if (suffix == '-start') starts.add(directives.length);
      directives.add(
        IgnoreDirective(
          file: relative,
          line: line,
          kinds: _parseKinds(body.substring(match.end)),
          wholeFile: suffix == '-file',
          endLine: suffix == '-start' ? line - 1 : null,
        ),
      );
    }
    return directives;
  }

  static final _marker = RegExp(
    '^$ignoreMarker'
    r'(-file|-start|-end)?(?=$|:|\s)',
  );

  Iterable<CommentToken> _comments(Token first) sync* {
    Token? token = first;
    while (token != null) {
      Token? comment = token.precedingComments;
      while (comment is CommentToken) {
        yield comment;
        comment = comment.next;
      }
      if (token.isEof) break;
      token = token.next;
    }
  }

  Set<CheckKind>? _parseKinds(String after) {
    if (!after.startsWith(':')) return null;
    final kinds = <CheckKind>{};
    for (final part in after.substring(1).split(',')) {
      final id = part.trim().split(RegExp(r'\s')).first;
      final kind = _kindById(id);
      if (kind != null) kinds.add(kind);
    }
    return kinds;
  }

  String _commentBody(String lexeme) {
    if (lexeme.startsWith('/*')) {
      var body = lexeme.substring(2);
      if (body.endsWith('*/')) body = body.substring(0, body.length - 2);
      return body;
    }
    var i = 0;
    while (i < lexeme.length && lexeme[i] == '/') {
      i++;
    }
    return lexeme.substring(i);
  }

  CheckKind? _kindById(String id) {
    for (final kind in CheckKind.values) {
      if (kind.id == id) return kind;
    }
    return null;
  }
}

extension _FirstWhereOrNull<E> on List<E> {
  E? firstWhereOrNull(bool Function(E) test) {
    for (final element in this) {
      if (test(element)) return element;
    }
    return null;
  }
}
