// dallow targets analyzer's unified element model (analyzer >= 14): the legacy
// `Element`/`Element2` split has collapsed back into a single `Element` model
// with a parallel `Fragment` tree. Source locations and `isSynthetic` now live
// on fragments; declaration nodes expose `declaredFragment` rather than
// `declaredElement`.

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;
import 'package:pubspec_parse/pubspec_parse.dart';

/// Thrown when no Dart SDK can be located to back the analyzer. dallow
/// resolves the package against a real SDK, so one must be discoverable.
class SdkNotFoundException implements Exception {
  const SdkNotFoundException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A hole in the symbol graph: a source file the analyzer could not resolve,
/// or a directive inside one whose URI it could not find. Every symbol that
/// is reachable only through that hole looks unreachable, so a graph with
/// problems reports confidently-wrong dead code unless the caller opts in.
class ResolutionProblem {
  const ResolutionProblem({
    required this.relativePath,
    required this.message,
    this.line,
  });

  /// Path relative to the analysed package root.
  final String relativePath;

  /// The line of the offending directive, or null when the whole file failed.
  final int? line;

  final String message;

  @override
  String toString() => line == null
      ? '$relativePath: $message'
      : '$relativePath:$line: $message';
}

/// Locates a Dart SDK root, or null if none can be found. Resolution order:
/// the `DART_SDK` environment variable, the running VM's own SDK (when dallow
/// is invoked via `dart`), then the first `dart` on `PATH` — covering both a
/// stand-alone SDK and a Flutter-bundled one. This lets a compiled binary,
/// which has no SDK of its own, resolve against whatever Dart is installed.
String? resolveSdkPath() {
  bool isSdkRoot(String dir) =>
      File(p.join(dir, 'version')).existsSync() &&
      Directory(p.join(dir, 'lib', '_internal')).existsSync();

  final env = Platform.environment['DART_SDK'];
  if (env != null && env.isNotEmpty && isSdkRoot(env)) return env;

  final vmSdk = p.dirname(p.dirname(Platform.resolvedExecutable));
  if (isSdkRoot(vmSdk)) return vmSdk;

  final dartOnPath = _which('dart');
  if (dartOnPath != null) {
    final binDir = p.dirname(_realpath(dartOnPath));
    final candidates = [
      p.dirname(binDir), // stand-alone SDK: <sdk>/bin/dart
      p.join(binDir, 'cache', 'dart-sdk'), // Flutter: <flutter>/bin/cache/...
    ];
    for (final candidate in candidates) {
      if (isSdkRoot(candidate)) return candidate;
    }
  }
  return null;
}

String? _which(String executable) {
  final command = Platform.isWindows ? 'where' : 'which';
  try {
    final result = Process.runSync(command, [executable]);
    if (result.exitCode != 0) return null;
    final output = (result.stdout as String).trim();
    if (output.isEmpty) return null;
    return output.split(RegExp(r'[\r\n]')).first.trim();
  } on ProcessException {
    return null;
  }
}

String _realpath(String path) {
  try {
    return File(path).resolveSymbolicLinksSync();
  } on FileSystemException {
    return path;
  }
}

/// A declared symbol in the analysed package — either a top-level declaration
/// or, when [isMember] is true, a class/mixin/enum/extension member.
class CodeNode {
  CodeNode({
    required this.element,
    required this.name,
    required this.absolutePath,
    required this.relativePath,
    required this.line,
    required this.isPrivate,
    required this.isUnderLibSrc,
    required this.isConsumerFile,
    required this.isPublicApi,
    this.isMember = false,
    this.owner,
    this.enclosingName,
  });

  final Element element;
  final String name;
  final String absolutePath;
  final String relativePath;
  final int line;
  final bool isPrivate;

  /// Declared under `lib/src/`, i.e. package-internal by convention.
  final bool isUnderLibSrc;

  /// Declared outside `lib/` (bin, test, example, tool, web, …) — a place
  /// that consumes the library rather than defining its public surface.
  final bool isConsumerFile;

  /// A public symbol declared directly under `lib/`, forming the package's
  /// exported API surface. Always false for members (a member's API status is
  /// derived from its [owner]).
  final bool isPublicApi;

  /// True when this node is a class member (method, getter, setter or field)
  /// rather than a top-level declaration.
  final bool isMember;

  /// The top-level node enclosing this member, or null for a top-level node.
  final CodeNode? owner;

  /// The simple name of the enclosing type, for member findings (e.g. `Foo`
  /// in `Foo.bar`).
  final String? enclosingName;

  final Set<CodeNode> references = {};
}

/// Cyclomatic and cognitive complexity measured in one walk of a body.
class FunctionComplexity {
  const FunctionComplexity({
    required this.symbol,
    required this.relativePath,
    required this.line,
    required this.complexity,
    this.cognitiveComplexity = 0,
    this.isClosure = false,
  });

  final String symbol;
  final String relativePath;
  final int line;
  final int complexity;
  final int cognitiveComplexity;

  /// Whether this is an anonymous function rather than a declared function,
  /// method or constructor.
  final bool isClosure;
}

/// The resolved symbol graph for a single package, plus the file-level import
/// graph used for circular-dependency detection.
class CodeGraph {
  CodeGraph._(this.rootPath, this._onExternalReference);

  final void Function(Element element, {required bool exported})?
  _onExternalReference;

  final String rootPath;

  final Map<Element, CodeNode> _nodes = {};

  /// Class/mixin/enum/extension members, keyed by their declaring element.
  final Map<Element, CodeNode> _memberNodes = {};

  /// File-level import edges, keyed by absolute path, restricted to files
  /// inside the analysed package.
  final Map<String, Set<String>> imports = {};

  /// Direct imports and exports for boundary checks. Includes conditional
  /// targets without changing the edges used for cycle detection.
  final Set<({String source, String target, int line})> importSites = {};

  final Set<CodeNode> _exportedApi = {};
  final List<FunctionComplexity> _functions = [];
  final List<ResolutionProblem> _resolutionProblems = [];
  final Set<CodeNode> _unownedReferences = {};

  // A conditional target in a sibling has no local node to attach an edge
  // to. Remember which default declarations were referenced or re-exported.
  Map<Element, bool>? _conditionalUses;

  /// Symbols referenced from code that no node owns — chiefly the members of
  /// an unnamed extension, which cannot be named and so cannot be traced to a
  /// caller. Such code is usable anywhere in its library, so everything it
  /// references is a reachability root.
  Set<CodeNode> get unownedReferences => _unownedReferences;

  /// Files and directives the analyzer could not resolve while building this
  /// graph. Non-empty means reachability results are untrustworthy.
  List<ResolutionProblem> get resolutionProblems =>
      List.unmodifiable(_resolutionProblems);

  Iterable<CodeNode> get nodes => _nodes.values;

  /// All registered class members (methods, getters, setters, fields).
  Iterable<CodeNode> get memberNodes => _memberNodes.values;

  /// Function, method, constructor, and closure complexity measurements.
  Iterable<FunctionComplexity> get functions => _functions;

  /// Nodes that form the package's public API surface, including symbols
  /// surfaced from `lib/src/` through a re-`export` from a public library.
  /// These are reachability roots: exporting a symbol is using it.
  Set<CodeNode> get exportedApi => _exportedApi;

  /// Resolves every `.dart` file reachable from [rootPath] and builds the
  /// symbol and import graphs.
  ///
  /// [sdkPath] overrides Dart SDK discovery; when omitted the SDK is located
  /// via [resolveSdkPath]. Throws [SdkNotFoundException] when none is found.
  /// [onExternalReference] collects references and public re-exports outside
  /// this graph for a recursive dead-code check.
  /// Set [collectImportSites] to populate [importSites].
  static Future<CodeGraph> build(
    String rootPath, {
    String? sdkPath,
    bool collectImportSites = false,
    void Function(Element element, {required bool exported})?
    onExternalReference,
  }) async {
    final sdk = sdkPath ?? resolveSdkPath();
    if (sdk == null) {
      throw const SdkNotFoundException(
        'Could not locate a Dart SDK. Install Dart and ensure `dart` is on '
        'PATH, or set the DART_SDK environment variable to the SDK root.',
      );
    }

    final graph = CodeGraph._(rootPath, onExternalReference);
    final collection = AnalysisContextCollection(
      includedPaths: [rootPath],
      sdkPath: sdk,
    );

    final paths = <String>[];
    for (final context in collection.contexts) {
      paths.addAll(context.contextRoot.analyzedFiles());
    }
    final dartFiles = paths.where((f) => f.endsWith('.dart')).toSet().toList()
      ..sort();

    final resolvedUnits = <ResolvedUnitResult>[];
    for (final path in dartFiles) {
      final context = collection.contextFor(path);
      final result = await context.currentSession.getResolvedUnit(path);
      if (result is ResolvedUnitResult) {
        resolvedUnits.add(result);
        graph
          .._registerDeclarations(result)
          .._recordUnresolvedDirectives(result);
      } else {
        graph._resolutionProblems.add(
          ResolutionProblem(
            relativePath: p.relative(path, from: rootPath),
            message:
                'the analyzer returned ${result.runtimeType} instead of '
                'a resolved unit',
          ),
        );
      }
    }

    if (onExternalReference != null && resolvedUnits.any(_hasAlternates)) {
      graph._conditionalUses = {};
    }
    for (final unit in resolvedUnits) {
      graph
        .._registerReferences(unit)
        .._registerImports(unit)
        .._registerExportedApi(unit)
        .._registerComplexity(unit);
    }
    for (final unit in resolvedUnits) {
      await graph._registerConditionalAlternates(
        unit,
        collection.contextFor(unit.path).currentSession,
        collectImportSites: collectImportSites,
      );
    }

    graph._conditionalUses = null;
    return graph;
  }

  static bool _hasAlternates(ResolvedUnitResult unit) => unit.unit.directives
      .whereType<NamespaceDirective>()
      .any((d) => d.configurations.isNotEmpty);

  void _rememberUse(Element element, {bool exported = false}) {
    final uses = _conditionalUses;
    if (uses == null) return;
    final declaration = element.baseElement;
    uses[declaration] = exported || (uses[declaration] ?? false);
    final owner = declaration.enclosingElement;
    if (owner is InstanceElement) uses[owner] ??= false;
  }

  /// Records every import or export in [result] of this package's own code
  /// that the analyzer could not resolve. Skipping such a directive silently
  /// drops the whole subtree behind it from the graph, which is what turns a
  /// missing `pub get` into a page of false dead-code findings.
  ///
  /// A hole is a relative URI, a `package:<this package>/` URI, or a package
  /// that `pubspec.yaml` declares but the analyzer could not find — the
  /// signature of a missing `pub get`, after which every class built on that
  /// package resolves to nothing. A package that is imported but *not*
  /// declared is the dependency check's `missing-dependency` finding, not a
  /// hole, and a `dart:` library that fails to resolve is an SDK problem.
  void _recordUnresolvedDirectives(ResolvedUnitResult result) {
    final relativePath = p.relative(result.path, from: rootPath);
    for (final directive in result.unit.directives) {
      final resolved = switch (directive) {
        ImportDirective() => directive.libraryImport?.importedLibrary,
        ExportDirective() => directive.libraryExport?.exportedLibrary,
        _ => null,
      };
      if (directive is! NamespaceDirective || resolved != null) continue;

      final uri = directive.uri.stringValue;
      if (uri == null) continue;
      final reason = _holeReason(uri);
      if (reason == null) continue;

      final keyword = directive is ImportDirective ? 'import' : 'export';
      _resolutionProblems.add(
        ResolutionProblem(
          relativePath: relativePath,
          line: _lineOf(result, directive.offset),
          message: "$keyword '$uri' could not be resolved ($reason)",
        ),
      );
    }
  }

  /// Why an unresolved [uri] leaves a hole in the graph, or null when it does
  /// not (an undeclared or `dart:` URI).
  String? _holeReason(String uri) {
    final parsed = Uri.tryParse(uri);
    if (parsed == null) return null;
    if (!parsed.hasScheme) return 'a file of this package';
    if (parsed.scheme != 'package') return null;
    final package = parsed.pathSegments.firstOrNull;
    if (package == null) return null;
    if (package == _pubspec?.name) return 'a file of this package';
    if (_declaredDependencies.contains(package)) {
      return "'$package' is declared in pubspec.yaml; run `pub get`";
    }
    return null;
  }

  late final Pubspec? _pubspec = _readPubspec();

  late final Set<String> _declaredDependencies = {
    ...?_pubspec?.dependencies.keys,
    ...?_pubspec?.devDependencies.keys,
  };

  Pubspec? _readPubspec() {
    final file = File(p.join(rootPath, 'pubspec.yaml'));
    if (!file.existsSync()) return null;
    try {
      return Pubspec.parse(file.readAsStringSync());
    } on Object {
      return null;
    }
  }

  /// Makes the alternates of a conditional import or export reachable
  /// whenever the default branch is.
  ///
  /// `import 'stub.dart' if (dart.library.io) 'io.dart';` resolves to
  /// `stub.dart` for analysis, so nothing ever references the symbols in
  /// `io.dart` even though that is the file that runs on the VM. The
  /// alternates declare the same names by construction, so each top-level
  /// name exported by an alternate is linked from the default library's
  /// symbol of the same name; when the default is reachable, so is the
  /// alternate. Only the symbol graph is touched — the file-level import
  /// graph keeps the analyzer's view, so this cannot introduce cycles.
  Future<void> _registerConditionalAlternates(
    ResolvedUnitResult result,
    AnalysisSession session, {
    required bool collectImportSites,
  }) async {
    final directives = result.unit.directives.whereType<NamespaceDirective>();
    for (final directive in directives) {
      if (!collectImportSites && directive.configurations.isEmpty) continue;
      final defaultLibrary = _defaultLibraryOf(directive);
      if (defaultLibrary == null) continue;

      void record(LibraryElement target) {
        if (!collectImportSites) return;
        final keyword = switch (directive) {
          ImportDirective() => directive.importKeyword,
          ExportDirective() => directive.exportKeyword,
        };
        importSites.add((
          source: result.path,
          target: target.firstFragment.source.fullName,
          line: _lineOf(result, keyword.offset),
        ));
      }

      record(defaultLibrary);
      for (final configuration in directive.configurations) {
        final alternate = await _libraryFor(configuration, result, session);
        if (alternate == null) continue;
        record(alternate);
        _linkAlternateLibrary(defaultLibrary, alternate);
      }
    }
  }

  /// The library a conditional directive resolves to for analysis.
  LibraryElement? _defaultLibraryOf(NamespaceDirective directive) =>
      switch (directive) {
        ImportDirective() => directive.libraryImport?.importedLibrary,
        ExportDirective() => directive.libraryExport?.exportedLibrary,
      };

  /// Links each top-level name [alternate] exports to the same name in
  /// [defaultLibrary], and their members likewise.
  void _linkAlternateLibrary(
    LibraryElement defaultLibrary,
    LibraryElement alternate,
  ) {
    final defaults = defaultLibrary.exportNamespace.definedNames2;
    for (final entry in alternate.exportNamespace.definedNames2.entries) {
      _linkAlternate(defaults[entry.key], entry.value, member: false);
    }
  }

  void _linkAlternate(Element? source, Element target, {required bool member}) {
    if (source == null) return;
    final lookup = member ? memberNodeOf : ownerOf;
    final from = lookup(source);
    final to = lookup(target);
    if (from != null && to != null) {
      from.references.add(to);
    } else {
      final exported = _conditionalUses?[source.baseElement];
      if (exported == null) return;
      if (to == null) {
        _onExternalReference?.call(target, exported: exported);
      } else {
        (exported ? _exportedApi : _unownedReferences).add(to);
      }
    }
    if (!member) _linkAlternateMembers(source, target);
  }

  /// Links each member of an alternate type to the same-named member of the
  /// default type, so a platform implementation's methods and fields are
  /// reachable exactly when the default's are.
  void _linkAlternateMembers(Element? defaultType, Element alternateType) {
    if (defaultType is! InstanceElement || alternateType is! InstanceElement) {
      return;
    }
    final members = <Element>[
      ...alternateType.methods,
      ...alternateType.fields,
      ...alternateType.getters,
      ...alternateType.setters,
    ];
    for (final member in members) {
      _linkAlternate(_counterpartIn(defaultType, member), member, member: true);
    }
  }

  /// The member of [type] with the same name and kind as [member].
  Element? _counterpartIn(InstanceElement type, Element member) {
    final name = member.name;
    if (name == null) return null;
    return switch (member) {
      MethodElement() => type.getMethod(name),
      FieldElement() => type.getField(name),
      GetterElement() => type.getGetter(name),
      SetterElement() => type.getSetter(name),
      _ => null,
    };
  }

  Future<LibraryElement?> _libraryFor(
    Configuration configuration,
    ResolvedUnitResult result,
    AnalysisSession session,
  ) async {
    final resolved = configuration.resolvedUri;
    if (resolved is DirectiveUriWithLibrary) return resolved.library;

    final text = configuration.uri.stringValue;
    if (text == null) return null;
    final uri = result.libraryElement.uri.resolve(text);
    final library = await session.getLibraryByUri(uri.toString());
    return library is LibraryElementResult ? library.element : null;
  }

  /// Records the public export surface of each public (`lib/`, non-`src`)
  /// library. Walking the resolved export namespace captures re-exports and
  /// `show`/`hide` combinators without re-implementing combinator logic.
  void _registerExportedApi(ResolvedUnitResult result) {
    final library = result.libraryElement;
    if (library.firstFragment.source.fullName != result.path) return;

    final relativePath = p.relative(result.path, from: rootPath);
    final isUnderLib = _isUnder(relativePath, 'lib');
    final isUnderLibSrc = _isUnder(relativePath, p.join('lib', 'src'));
    if (!isUnderLib || isUnderLibSrc) return;

    for (final element in library.exportNamespace.definedNames2.values) {
      _rememberUse(element, exported: true);
      final node = ownerOf(element);
      if (node != null) {
        _exportedApi.add(node);
      } else {
        _onExternalReference?.call(element, exported: true);
      }
    }
  }

  /// The name of [element] when it is a real declaration written in the file
  /// behind [result]; null for an unnamed or synthetic element, or one
  /// declared in another file of the same library.
  String? _declaredNameIn(ResolvedUnitResult result, Element element) {
    final name = element.name;
    if (name == null || name.isEmpty) return null;
    if (_isSyntheticProperty(element)) return null;
    final source = element.firstFragment.libraryFragment?.source.fullName;
    return result.path == source ? name : null;
  }

  void _registerDeclarations(ResolvedUnitResult result) {
    final relativePath = p.relative(result.path, from: rootPath);
    final isUnderLib = _isUnder(relativePath, 'lib');
    final isUnderLibSrc = _isUnder(relativePath, p.join('lib', 'src'));
    final isConsumerFile = !isUnderLib;

    for (final element in _topLevelElements(result.libraryElement)) {
      final name = _declaredNameIn(result, element);
      if (name == null) continue;
      final fragment = element.firstFragment;

      final isPrivate = name.startsWith('_');
      final node = CodeNode(
        element: element,
        name: name,
        absolutePath: result.path,
        relativePath: relativePath,
        line: _lineOf(result, fragment.nameOffset),
        isPrivate: isPrivate,
        isUnderLibSrc: isUnderLibSrc,
        isConsumerFile: isConsumerFile,
        isPublicApi: isUnderLib && !isUnderLibSrc && !isPrivate,
      );
      _nodes[element] = node;

      // Register the members of types so dead-code analysis can reach below the
      // top-level granularity (unused methods/fields). Functions, typedefs and
      // variables have no members.
      if (element is InstanceElement) {
        _registerMembers(
          node,
          element,
          result,
          relativePath: relativePath,
          isUnderLibSrc: isUnderLibSrc,
          isConsumerFile: isConsumerFile,
        );
      }
    }
  }

  /// Registers the declared members (methods, explicit getters/setters and
  /// fields) of [type] as member nodes owned by [owner]. Synthetic members,
  /// constructors and enum constants are skipped: they are either implicit or
  /// reached through their type rather than as standalone dead candidates.
  void _registerMembers(
    CodeNode owner,
    InstanceElement type,
    ResolvedUnitResult result, {
    required String relativePath,
    required bool isUnderLibSrc,
    required bool isConsumerFile,
  }) {
    // The representation field of an `extension type` is implicit to the type
    // and always "used"; never report it as a standalone dead field.
    final representation = type is ExtensionTypeElement
        ? type.representation
        : null;
    final members = <Element>[
      ...type.methods,
      ...type.fields.where(
        (f) =>
            !_isSyntheticProperty(f) &&
            !f.isEnumConstant &&
            f != representation,
      ),
      ...type.getters.where((a) => !_isSyntheticProperty(a)),
      ...type.setters.where((a) => !_isSyntheticProperty(a)),
    ];

    for (final element in members) {
      final name = _declaredNameIn(result, element);
      if (name == null) continue;
      final fragment = element.firstFragment;

      _memberNodes[element] = CodeNode(
        element: element,
        name: name,
        absolutePath: result.path,
        relativePath: relativePath,
        line: _lineOf(result, fragment.nameOffset),
        isPrivate: name.startsWith('_'),
        isUnderLibSrc: isUnderLibSrc,
        isConsumerFile: isConsumerFile,
        isPublicApi: false,
        isMember: true,
        owner: owner,
        enclosingName: type.name,
      );
    }
  }

  void _registerReferences(ResolvedUnitResult result) {
    result.unit.accept(_ReferenceVisitor(this));
  }

  void _registerComplexity(ResolvedUnitResult result) {
    result.unit.accept(_ComplexityCollector(this, result));
  }

  void _registerImports(ResolvedUnitResult result) {
    final from = result.path;
    final library = result.libraryElement;
    final edges = imports.putIfAbsent(from, () => {});
    final targets = <LibraryElement>[
      ...library.fragments.expand((fragment) => fragment.importedLibraries),
      ...library.exportedLibraries,
    ];
    for (final target in targets) {
      final resolved = target.firstFragment.source.fullName;
      if (resolved != from && p.isWithin(rootPath, resolved)) {
        edges.add(resolved);
      }
    }
  }

  /// Maps a referenced [element] to its member node, or null when it is not a
  /// registered member. A synthetic property accessor (the implicit getter or
  /// setter of a field) is unwrapped to its backing field, so reading or
  /// writing a field resolves to the field's node. A member referenced inside
  /// a generic type is a substituted element; it is unwrapped to the
  /// declaration it was substituted from ([Element.baseElement]).
  CodeNode? memberNodeOf(Element? element) {
    var current = element?.baseElement;
    if (current is PropertyAccessorElement && _isSyntheticProperty(current)) {
      current = current.variable;
    }
    if (current == null) return null;
    return _memberNodes[current];
  }

  /// Maps an arbitrary referenced [element] back to the top-level [CodeNode]
  /// that owns it, or null when it lives outside this package.
  CodeNode? ownerOf(Element? element) {
    var current = element;
    while (current != null) {
      if (current is PropertyAccessorElement && _isSyntheticProperty(current)) {
        current = current.variable;
        continue;
      }
      final node = _nodes[current];
      if (node != null) return node;
      final enclosing = current.enclosingElement;
      if (enclosing is LibraryElement || enclosing == null) break;
      current = enclosing;
    }
    return null;
  }

  /// Whether [element] is an implicitly-induced property: the synthetic getter
  /// or setter of a variable, or the synthetic backing variable of an explicit
  /// getter/setter. The unified model has no blanket `isSynthetic` flag, so the
  /// induced-vs-declared distinction is read from `isOriginDeclaration`.
  static bool _isSyntheticProperty(Element element) {
    if (element is PropertyAccessorElement) return !element.isOriginDeclaration;
    if (element is PropertyInducingElement) return !element.isOriginDeclaration;
    return false;
  }

  Iterable<Element> _topLevelElements(LibraryElement library) sync* {
    // The unified element model exposes top-level declarations directly on the
    // library, merged across its fragments. Synthetic accessors that back a
    // top-level variable are filtered out at registration via
    // `_isSyntheticProperty`, so getters and setters can be yielded wholesale
    // here.
    yield* library.topLevelFunctions;
    yield* library.classes;
    yield* library.enums;
    yield* library.mixins;
    yield* library.extensions;
    yield* library.extensionTypes;
    yield* library.typeAliases;
    yield* library.topLevelVariables;
    yield* library.getters;
    yield* library.setters;
  }

  int _lineOf(ResolvedUnitResult result, int? offset) {
    if (offset == null || offset < 0) return 0;
    return result.lineInfo.getLocation(offset).lineNumber;
  }

  static bool _isUnder(String relativePath, String dir) {
    final normalized = p.normalize(relativePath);
    return normalized == dir || p.isWithin(dir, normalized);
  }
}

class _ReferenceVisitor extends RecursiveAstVisitor<void> {
  _ReferenceVisitor(this._graph);

  final CodeGraph _graph;
  CodeNode? _current;

  void _withOwner(Element? owner, void Function() body) {
    // Prefer the most specific (member) node so references made inside a member
    // body are attributed to that member, not just its enclosing type.
    final node = _graph.memberNodeOf(owner) ?? _graph.ownerOf(owner);
    final previous = _current;
    if (node != null) _current = node;
    body();
    _current = previous;
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitFunctionDeclaration(node),
    );
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitClassDeclaration(node),
    );
  }

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitEnumDeclaration(node),
    );
  }

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitMixinDeclaration(node),
    );
  }

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitExtensionDeclaration(node),
    );
  }

  @override
  void visitGenericTypeAlias(GenericTypeAlias node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitGenericTypeAlias(node),
    );
  }

  @override
  void visitFunctionTypeAlias(FunctionTypeAlias node) {
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitFunctionTypeAlias(node),
    );
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    // Covers methods, operators and explicit getters/setters.
    _withOwner(
      node.declaredFragment?.element,
      () => super.visitMethodDeclaration(node),
    );
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    _visitVariables(node.metadata, node.fields);
  }

  /// Attributes the annotations and declared type of a variable list to its
  /// first variable, and each initialiser to the variable it initialises.
  void _visitVariables(
    NodeList<Annotation> metadata,
    VariableDeclarationList list,
  ) {
    final variables = list.variables;
    final first = variables.isEmpty
        ? null
        : variables.first.declaredFragment?.element;
    _withOwner(first, () {
      metadata.accept(this);
      list.type?.accept(this);
    });
    for (final variable in variables) {
      _withOwner(
        variable.declaredFragment?.element,
        () => variable.accept(this),
      );
    }
  }

  @override
  void visitFieldFormalParameter(FieldFormalParameter node) {
    // `MyClass(this.x)` initialises field `x`; treat it as a use so a field
    // only ever set through a constructor is not reported as dead.
    final element = node.declaredFragment?.element;
    if (element is FieldFormalParameterElement) _record(element.field);
    super.visitFieldFormalParameter(node);
  }

  @override
  void visitSuperFormalParameter(SuperFormalParameter node) {
    // `MyClass(super.x)` forwards to a superclass field formal; keep that
    // field alive too.
    final element = node.declaredFragment?.element;
    if (element is SuperFormalParameterElement) {
      final forwarded = element.superConstructorParameter;
      if (forwarded is FieldFormalParameterElement) _record(forwarded.field);
    }
    super.visitSuperFormalParameter(node);
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    _visitVariables(node.metadata, node.variables);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    _record(node.element);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    _record(node.element);
    super.visitNamedType(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _recordAssignment(node);
    _record(node.element);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    _recordAssignment(node);
    _record(node.element);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _recordAssignment(node);
    _record(node.element);
    super.visitPostfixExpression(node);
  }

  // An operator, a `call()` and a pattern's getter are invoked without their
  // name appearing as an identifier: the analyzer resolves each onto the
  // expression that uses it.

  @override
  void visitBinaryExpression(BinaryExpression node) {
    _record(node.element);
    super.visitBinaryExpression(node);
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    _record(node.element);
    super.visitIndexExpression(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    _record(node.element);
    super.visitFunctionExpressionInvocation(node);
  }

  @override
  void visitPatternField(PatternField node) {
    _record(node.element);
    super.visitPatternField(node);
  }

  /// The target of an assignment carries no element of its own: the analyzer
  /// resolves it onto the enclosing expression instead. A compound form
  /// (`x++`, `x += 1`, `x ??= y`) reads the target, which is a use. A write
  /// is a use only when it runs declared code — a setter or an `[]=`
  /// operator — so a field that is merely assigned and never read stays
  /// unused.
  void _recordAssignment(CompoundAssignmentExpression node) {
    _record(node.readElement);
    final written = node.writeElement;
    final runsDeclaredCode =
        written is MethodElement ||
        (written is SetterElement && !CodeGraph._isSyntheticProperty(written));
    if (runsDeclaredCode) _record(written);
  }

  void _record(Element? referenced) {
    if (referenced == null) return;
    _graph._rememberUse(referenced);
    final memberTarget = _graph.memberNodeOf(referenced);
    final topLevelTarget = _graph.ownerOf(referenced);
    if (memberTarget == null && topLevelTarget == null) {
      _graph._onExternalReference?.call(referenced, exported: false);
      return;
    }

    final from = _current;
    if (from == null) {
      if (memberTarget != null) _graph._unownedReferences.add(memberTarget);
      if (topLevelTarget != null) {
        _graph._unownedReferences.add(topLevelTarget);
      }
      return;
    }

    // The enclosing scope reaches both the referenced member (if the reference
    // resolves to one) and its top-level owner, so member-level and top-level
    // reachability stay independently correct.
    _addEdge(from, memberTarget);
    _addEdge(from, topLevelTarget);

    // Preserve the pre-member-analysis invariant: a reference made inside a
    // member body also counts as a *top-level* use by the enclosing type —
    // exactly as it did when the type was the only recorded scope. This keeps
    // top-level reachability a true superset of the old behaviour (byte-for-
    // byte), independent of whether the member itself is reachable, so a
    // member-level false positive can never demote a top-level symbol. Only the
    // top-level owner edge is replayed (not the member edge): leaking the
    // member target through the owner would mask genuinely-dead members
    // referenced only from other dead members.
    if (from.isMember) _addEdge(from.owner, topLevelTarget);
  }

  void _addEdge(CodeNode? from, CodeNode? target) {
    if (from == null || target == null || identical(from, target)) return;
    from.references.add(target);
  }
}

class _ComplexityCollector extends RecursiveAstVisitor<void> {
  _ComplexityCollector(this._graph, this._result);

  final CodeGraph _graph;
  final ResolvedUnitResult _result;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _record(node.name.lexeme, node.functionExpression.body);
    node.functionExpression.body.accept(this);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _record(_methodName(node), node.body);
    node.body.accept(this);
  }

  String _methodName(MethodDeclaration node) {
    final owner = _enclosingTypeName(node);
    return owner == null ? node.name.lexeme : '$owner.${node.name.lexeme}';
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _record(_constructorName(node) ?? '<constructor>', node.body);
    node.body.accept(this);
  }

  String? _constructorName(ConstructorDeclaration node) {
    final owner = _enclosingTypeName(node);
    if (owner == null) return null;
    return node.name == null ? owner : '$owner.${node.name!.lexeme}';
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (node.parent is FunctionDeclaration) return;
    final line = _result.lineInfo.getLocation(node.offset).lineNumber;
    _record(
      '${_enclosingCallableName(node) ?? '<closure>'}.<closure>:$line',
      node.body,
      isClosure: true,
    );
    node.body.accept(this);
  }

  void _record(String symbol, FunctionBody body, {bool isClosure = false}) {
    final counter = _ComplexityCounter();
    body.accept(counter);
    _graph._functions.add(
      FunctionComplexity(
        symbol: symbol,
        relativePath: p.relative(_result.path, from: _graph.rootPath),
        line: _result.lineInfo.getLocation(body.parent!.offset).lineNumber,
        complexity: counter.complexity,
        cognitiveComplexity: counter.cognitive,
        isClosure: isClosure,
      ),
    );
  }

  String? _enclosingTypeName(AstNode node) {
    var current = node.parent;
    while (current != null) {
      // `ClassDeclaration`/`EnumDeclaration` moved their name token onto a
      // `namePart` in the unified AST; mixins and extensions keep `name`.
      if (current is ClassDeclaration) return current.namePart.typeName.lexeme;
      if (current is MixinDeclaration) return current.name.lexeme;
      if (current is EnumDeclaration) return current.namePart.typeName.lexeme;
      if (current is ExtensionDeclaration) {
        return current.name?.lexeme ?? '<extension>';
      }
      current = current.parent;
    }
    return null;
  }

  String? _enclosingCallableName(AstNode node) {
    var current = node.parent;
    while (current != null) {
      if (current is FunctionDeclaration) return current.name.lexeme;
      if (current is MethodDeclaration) return _methodName(current);
      if (current is ConstructorDeclaration) return _constructorName(current);
      if (current is VariableDeclaration) return current.name.lexeme;
      current = current.parent;
    }
    return null;
  }
}

class _ComplexityCounter extends RecursiveAstVisitor<void> {
  _ComplexityCounter();

  int complexity = 1;
  int cognitive = 0;
  int _depth = 0;

  /// A nested decision costs one point plus its enclosing decision depth.
  void _nested(AstNode node) {
    cognitive += 1 + _depth;
    _depth++;
    node.visitChildren(this);
    _depth--;
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {}

  @override
  void visitFunctionExpression(FunctionExpression node) {}

  @override
  void visitIfStatement(IfStatement node) {
    complexity++;
    final parent = node.parent;
    _branches(
      node.expression,
      node.caseClause,
      node.thenStatement,
      node.elseStatement,
      continuation: parent is IfStatement && parent.elseStatement == node,
    );
  }

  @override
  void visitIfElement(IfElement node) {
    final parent = node.parent;
    _branches(
      node.expression,
      node.caseClause,
      node.thenElement,
      node.elseElement,
      continuation: parent is IfElement && parent.elseElement == node,
    );
  }

  // An else-if chain introduces only one level of nesting in either form.
  void _branches(
    Expression condition,
    CaseClause? pattern,
    AstNode thenBranch,
    AstNode? otherwise, {
    required bool continuation,
  }) {
    cognitive += continuation ? 1 : 1 + _depth;
    condition.accept(this);
    pattern?.accept(this);
    _body(thenBranch);
    if (otherwise == null) return;
    if (otherwise is IfStatement || otherwise is IfElement) {
      otherwise.accept(this);
    } else {
      cognitive++;
      _body(otherwise);
    }
  }

  void _body(AstNode body) {
    _depth++;
    body.accept(this);
    _depth--;
  }

  void _loop(AstNode header, AstNode body) {
    complexity++;
    cognitive += 1 + _depth;
    header.accept(this);
    _body(body);
  }

  @override
  void visitForStatement(ForStatement node) =>
      _loop(node.forLoopParts, node.body);

  @override
  void visitForElement(ForElement node) => _loop(node.forLoopParts, node.body);

  @override
  void visitWhileStatement(WhileStatement node) =>
      _loop(node.condition, node.body);

  @override
  void visitDoStatement(DoStatement node) => _loop(node.condition, node.body);

  // A switch is a single cognitive decision, regardless of arm count.
  @override
  void visitSwitchStatement(SwitchStatement node) => _nested(node);

  @override
  void visitSwitchExpression(SwitchExpression node) => _nested(node);

  @override
  void visitSwitchCase(SwitchCase node) {
    complexity++;
    super.visitSwitchCase(node);
  }

  @override
  void visitSwitchPatternCase(SwitchPatternCase node) {
    complexity++;
    super.visitSwitchPatternCase(node);
  }

  @override
  void visitSwitchExpressionCase(SwitchExpressionCase node) {
    complexity++;
    super.visitSwitchExpressionCase(node);
  }

  @override
  void visitCatchClause(CatchClause node) {
    complexity++;
    _nested(node);
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    complexity++;
    _nested(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final type = node.operator.type;
    if (_logical(type)) {
      _visitSequence(node, null);
      return;
    }
    if (type == TokenType.QUESTION_QUESTION) complexity++;
    super.visitBinaryExpression(node);
  }

  bool _logical(TokenType type) =>
      type == TokenType.AMPERSAND_AMPERSAND || type == TokenType.BAR_BAR;

  /// Visit a chain in source order. Each operator increases cyclomatic
  /// complexity, but only a change of operator starts a new cognitive run.
  TokenType? _visitSequence(Expression node, TokenType? previous) {
    if (node is ParenthesizedExpression) {
      return _visitSequence(node.expression, previous);
    }
    if (node is! BinaryExpression || !_logical(node.operator.type)) {
      node.accept(this);
      return previous;
    }
    final left = _visitSequence(node.leftOperand, previous);
    final type = node.operator.type;
    complexity++;
    if (type != left) cognitive++;
    return _visitSequence(node.rightOperand, type);
  }
}
