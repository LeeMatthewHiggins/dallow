import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/diagnostic/diagnostic.dart' as diagnostics;
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:dallow/src/fix/line_patch.dart';
import 'package:dallow/src/graph/code_graph.dart';
import 'package:path/path.dart' as p;

typedef DeadSymbol = ({String symbol, int line});

/// Plan edits only in self-contained libraries with resolved imports.
/// Reanalyse the proposed contents in memory before accepting any edit.
Future<List<LinePatch>> declarationPatches(
  String root,
  Map<String, String> sources,
  Map<String, Set<DeadSymbol>> candidates,
) async {
  if (candidates.isEmpty) return const [];
  final provider = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
  final contexts = AnalysisContextCollection(
    includedPaths: [root],
    resourceProvider: provider,
    sdkPath: resolveSdkPath(),
  );
  try {
    final patches = <LinePatch>[];
    for (final entry in candidates.entries) {
      final path = p.join(root, entry.key);
      final context = contexts.contextFor(path);
      final before = await context.currentSession.getResolvedUnit(path);
      if (before is! ResolvedUnitResult || !_canEdit(before)) continue;
      if (before.content != sources[entry.key]) continue;
      final patch = _plan(before, entry.key, entry.value);
      if (patch.isEmpty) continue;
      provider.setOverlay(path, content: patch.result, modificationStamp: 1);
      context.changeFile(path);
      await context.applyPendingFileChanges();
      final after = await context.currentSession.getResolvedUnit(path);
      if (after is ResolvedUnitResult &&
          after.content == patch.result &&
          _safe(before, after)) {
        patches.add(patch);
      }
    }
    return patches;
  } finally {
    await contexts.dispose();
  }
}

bool _canEdit(ResolvedUnitResult result) {
  if (!LinePatch.supports(result.content)) return false;
  if (result.diagnostics.any((d) => d.severity == diagnostics.Severity.error)) {
    return false;
  }
  return result.unit.directives.every(_resolvedDirective);
}

bool _resolvedDirective(Directive directive) => switch (directive) {
  PartDirective() || PartOfDirective() => false,
  ImportDirective() =>
    directive.configurations.isEmpty &&
        directive.libraryImport?.importedLibrary != null,
  ExportDirective() =>
    directive.configurations.isEmpty &&
        directive.libraryExport?.exportedLibrary != null,
  _ => true,
};

// Removing a function could leave an unused import or expose another warning.
bool _safe(ResolvedUnitResult before, ResolvedUnitResult after) {
  final existing = before.diagnostics.map((d) => d.message).toList();
  return _canEdit(after) &&
      after.diagnostics.every((d) => existing.remove(d.message));
}

typedef _Candidate = ({String name, int first, int last});

LinePatch _plan(ResolvedUnitResult unit, String file, Set<DeadSymbol> dead) {
  final candidates = _declarations(unit, dead).toList();
  while (true) {
    final patch = LinePatch(file, unit.content);
    for (final candidate in candidates) {
      for (var i = candidate.first; i <= candidate.last; i++) {
        patch.replace(i);
      }
    }
    // Any mention in retained text (even a dynamic call, comment, write or
    // string) vetoes deletion. Restoring one body may restore further uses.
    final kept = _identifier.allMatches(patch.result).map((m) => m[0]).toSet();
    final count = candidates.length;
    candidates.removeWhere((candidate) => kept.contains(candidate.name));
    if (count == candidates.length) return patch;
  }
}

final _identifier = RegExp(r'_[a-zA-Z0-9_$]+');

Iterable<_Candidate> _declarations(
  ResolvedUnitResult unit,
  Set<DeadSymbol> dead,
) sync* {
  for (final declaration in unit.unit.declarations) {
    yield* _candidate(unit, declaration, '', dead);
    if (declaration is! ClassDeclaration) continue;
    final owner = declaration.namePart.typeName.lexeme;
    for (final member in declaration.body.members) {
      yield* _candidate(unit, member, '$owner.', dead);
    }
  }
}

Iterable<_Candidate> _candidate(
  ResolvedUnitResult unit,
  AnnotatedNode node,
  String prefix,
  Set<DeadSymbol> dead,
) sync* {
  if (node.metadata.isNotEmpty || node.documentationComment != null) return;
  final name = _eligibleName(node);
  if (name == null || !name.lexeme.startsWith('_')) return;
  final line = unit.lineInfo.getLocation(name.offset).lineNumber;
  if (!dead.contains((symbol: '$prefix${name.lexeme}', line: line))) return;
  if (_containsComment(node)) return;
  final start = unit.lineInfo.getLocation(node.offset);
  final end = unit.lineInfo.getLocation(node.end);
  final source = unit.content;
  final first = source.lastIndexOf('\n', node.offset) + 1;
  final last = source.indexOf('\n', node.end);
  if (source.substring(first, node.offset).trim().isNotEmpty) return;
  if (source.substring(node.end, last < 0 ? null : last).trim().isNotEmpty) {
    return;
  }
  yield (
    name: name.lexeme,
    first: start.lineNumber - 1,
    last: end.lineNumber - 1,
  );
}

// Comments inside a declaration would disappear with the deleted lines.
// Comments before its first token or after its last remain outside the edit.
bool _containsComment(AnnotatedNode node) {
  var token = node.beginToken.next;
  while (token != null && token.offset < node.end) {
    if (token.precedingComments != null) return true;
    token = token.next;
  }
  return false;
}

// Private functions and methods do not execute at declaration time. Only
// remove constants among variables, avoiding side effects and grouped names.
Token? _eligibleName(AnnotatedNode node) => switch (node) {
  FunctionDeclaration(
    isGetter: false,
    isSetter: false,
    externalKeyword: null,
  ) =>
    node.name,
  MethodDeclaration(
    isGetter: false,
    isSetter: false,
    externalKeyword: null,
  )
      when node.body is! EmptyFunctionBody =>
    node.name,
  TopLevelVariableDeclaration() => _constantName(node.variables),
  FieldDeclaration() => _constantName(node.fields),
  _ => null,
};

Token? _constantName(VariableDeclarationList variables) =>
    variables.isConst ? variables.variables.singleOrNull?.name : null;
