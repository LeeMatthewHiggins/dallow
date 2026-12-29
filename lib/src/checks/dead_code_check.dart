// dallow targets analyzer's unified element model (analyzer >= 14); the element
// subtype checks below use the current `GetterElement`/`SetterElement` split and
// read inheritance annotations through `Element.metadata`.

import 'package:analyzer/dart/element/element.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/graph/code_graph.dart';
import 'package:dallow/src/workspace/sibling_references.dart';

/// Flags symbols — both top-level declarations and class members — that are
/// unreachable from any entrypoint.
///
/// **Top-level roots** (treated as reachable) are every symbol declared in a
/// consumer file (bin, test, example, …), every public symbol declared directly
/// under `lib/`, and every symbol surfaced through a public library's export
/// namespace (re-exports from `lib/src/`). A top-level symbol is reported when
/// it is unreachable from those roots and is either private or lives under
/// `lib/src/`.
///
/// **Member roots** (reachable) are: members declared in consumer files; public
/// members of public-API classes (callable by external code); and members that
/// participate in inheritance — anything annotated `@override`/`@protected`/…,
/// any member overriding a supertype member, and any member overridden by a
/// subtype (it may be invoked through dynamic dispatch). A member is reported
/// when it is unreachable, not an inheritance participant, and either private
/// or declared on a non-public-API (e.g. `lib/src`) type. Public members of
/// public-API classes are never reported — exactly as for top-level symbols.
///
/// **Declared entrypoints** — any symbol annotated
/// `@pragma('vm:entry-point')`, and every member of a type so annotated — are
/// roots too: the VM or native code calls them without a Dart reference. So
/// are the fields of a `dart:ffi` `Struct` or `Union`, which describe a native
/// memory layout whether or not Dart reads each one.
///
/// A getter is not reported while the setter of the same property is in use:
/// the pair is one property, and Dart style asks for a getter wherever there
/// is a setter.
///
/// The check is deliberately conservative: a false "dead member" is worse than
/// a miss, so anything reachable through inheritance or an annotation is kept.
class DeadCodeCheck {
  const DeadCodeCheck({
    this.isEntry,
    this.usedAnnotations = const {},
    this.siblings,
  });

  final bool Function(String relativePath)? isEntry;
  final Set<String> usedAnnotations;
  final SiblingReferences? siblings;

  List<Finding> run(CodeGraph graph) {
    final participants = _inheritanceParticipants(graph);
    final surface = _PublicSurface(graph);
    final reachable = _reachableFrom(graph, participants, surface);
    siblings?.watch(graph, reachable);

    return [
      ..._topLevelFindings(graph, reachable),
      for (final node in graph.memberNodes)
        if (!participants.contains(node) &&
            _isDeadMember(node, graph, reachable, surface))
          _memberFinding(node),
    ]..sort(compareFindingsByLocation);
  }

  bool _isDeadTopLevel(CodeNode node, Set<CodeNode> reachable) =>
      !reachable.contains(node) && (node.isPrivate || node.isUnderLibSrc);

  /// Only group findings if the file contributes no live declarations.
  /// A barrel or an unnamed extension can be used without referring to
  /// any named declaration in the file itself.
  Iterable<Finding> _topLevelFindings(
    CodeGraph graph,
    Set<CodeNode> reachable,
  ) sync* {
    final live = <String>{};
    final dead = <String, List<CodeNode>>{};
    for (final node in graph.nodes) {
      if (_isDeadTopLevel(node, reachable)) {
        (dead[node.relativePath] ??= []).add(node);
      } else {
        live.add(node.absolutePath);
        // A reachable part needs the defining file that declares it.
        final definingFile =
            node.element.library?.firstFragment.source.fullName;
        if (definingFile != null) live.add(definingFile);
      }
    }
    for (final MapEntry(key: path, value: nodes) in dead.entries) {
      if (live.contains(nodes.first.absolutePath) ||
          _hasImplicitUses(nodes.first, graph)) {
        yield* nodes.map(_topLevelFinding);
      } else {
        yield Finding(
          kind: CheckKind.unusedFile,
          groupedFindings: nodes.map(_topLevelFinding).toList(growable: false),
          severity: Severity.warning,
          message:
              'No declaration in this file is reachable from an entrypoint.',
          file: path,
          line: nodes.map((n) => n.line).reduce((a, b) => a < b ? a : b),
        );
      }
    }
  }

  bool _hasImplicitUses(CodeNode node, CodeGraph graph) {
    final library = node.element.library;
    if (library == null) return true;
    if (library.firstFragment.source.fullName == node.absolutePath &&
        (library.exportedLibraries.isNotEmpty ||
            _hasSkippedPart(library, graph))) {
      return true;
    }
    return library.extensions.any(
      (e) =>
          e.name == null &&
          e.firstFragment.libraryFragment.source.fullName == node.absolutePath,
    );
  }

  // An analyzer exclusion can omit a part from the graph even though its
  // declarations are still visible through the library's public API.
  bool _hasSkippedPart(LibraryElement library, CodeGraph graph) {
    for (final fragment in library.fragments) {
      for (final part in fragment.partIncludes) {
        final path = part.includedFragment?.source.fullName;
        if (path == null || !graph.imports.containsKey(path)) return true;
      }
    }
    return false;
  }

  bool _isDeadMember(
    CodeNode node,
    CodeGraph graph,
    Set<CodeNode> reachable,
    _PublicSurface surface,
  ) {
    if (reachable.contains(node) || node.isConsumerFile) return false;
    // A member of a dead type is covered by the finding for the type.
    final owner = node.owner;
    if (owner != null && !reachable.contains(owner)) return false;
    return _memberReportable(node, surface) &&
        !_setterIsInUse(node, graph, reachable);
  }

  Finding _topLevelFinding(CodeNode node) => Finding(
    kind: CheckKind.deadCode,
    severity: Severity.warning,
    message:
        "Unused ${_describe(node)} '${node.name}' is never "
        'referenced from any entrypoint.',
    file: node.relativePath,
    line: node.line,
    symbol: node.name,
  );

  Finding _memberFinding(CodeNode node) {
    final qualified = '${node.enclosingName}.${node.name}';
    return Finding(
      kind: CheckKind.deadCode,
      severity: Severity.warning,
      message:
          "Unused ${_describeMember(node)} '$qualified' is never "
          'referenced from any entrypoint.',
      file: node.relativePath,
      line: node.line,
      symbol: qualified,
    );
  }

  Set<CodeNode> _reachableFrom(
    CodeGraph graph,
    Set<CodeNode> participants,
    _PublicSurface surface,
  ) {
    final seeds = <CodeNode>[
      ...graph.nodes.where(
        (n) => n.isConsumerFile || n.isPublicApi || _isUsedFromOutsideDart(n),
      ),
      ...graph.exportedApi,
      ...graph.unownedReferences,
      ...?siblings?.roots(graph),
      if (usedAnnotations.isNotEmpty) ..._annotationRoots(graph),
      ...graph.memberNodes.where(
        (m) =>
            m.isConsumerFile ||
            participants.contains(m) ||
            _isUsedFromOutsideDart(m) ||
            (!m.isPrivate && surface.exposesMembersOf(m.owner)),
      ),
    ];

    final reachable = <CodeNode>{};
    final queue = <CodeNode>[...seeds];
    while (queue.isNotEmpty) {
      final node = queue.removeLast();
      if (!reachable.add(node)) continue;
      queue.addAll(node.references);
    }
    return reachable;
  }

  /// A type annotation covers all members. An annotation on one member
  /// also keeps its declaring type, but doesn't expose sibling members.
  Iterable<CodeNode> _annotationRoots(CodeGraph graph) sync* {
    final annotated = graph.nodes.where((n) => _isAnnotated(n.element)).toSet();
    yield* annotated;
    // Constructors and enum constants are represented by their enclosing
    // type in the graph. Keep that type without exposing unrelated members.
    for (final node in graph.nodes) {
      final type = node.element;
      if (type is! InterfaceElement) continue;
      if (type.constructors.any(_isAnnotated) ||
          (type is EnumElement && type.constants.any(_isAnnotated))) {
        yield node;
      }
    }
    for (final member in graph.memberNodes) {
      final owner = member.owner;
      if (annotated.contains(owner)) {
        yield member;
      } else if (_isAnnotated(member.element)) {
        yield member;
        if (owner != null) yield owner;
      }
    }
  }

  /// Match the resolved name so import prefixes and named constructors
  /// don't affect how a configured annotation is recognised.
  bool _isAnnotated(Element element) {
    for (final annotation in element.metadata.annotations) {
      final name = switch (annotation.element) {
        ConstructorElement(:final enclosingElement) => enclosingElement.name,
        GetterElement(:final name) => name,
        _ => null,
      };
      if (usedAnnotations.contains(name)) return true;
    }
    return false;
  }

  /// True when the VM or native code uses [node] without a Dart reference:
  /// it, or the type that declares it, carries `@pragma('vm:entry-point')`,
  /// or it is a field of a native `Struct` or `Union`.
  bool _isUsedFromOutsideDart(CodeNode node) {
    if (isEntry?.call(node.relativePath) ?? false) return true;
    final owner = node.owner;
    if (_hasEntryPointPragma(node.element)) return true;
    if (owner == null) return false;
    return _hasEntryPointPragma(owner.element) ||
        _isNativeLayout(owner.element);
  }

  bool _isNativeLayout(Element type) =>
      type is InterfaceElement &&
      type.allSupertypes.any(
        (supertype) =>
            supertype.element.library.uri == _ffiLibrary &&
            _nativeLayoutTypes.contains(supertype.element.name),
      );

  static final Uri _ffiLibrary = Uri.parse('dart:ffi');
  static const Set<String> _nativeLayoutTypes = {'Struct', 'Union'};

  /// True when [node] is a getter whose matching setter is reachable.
  bool _setterIsInUse(
    CodeNode node,
    CodeGraph graph,
    Set<CodeNode> reachable,
  ) {
    final element = node.element;
    if (element is! GetterElement) return false;
    final setter = graph.memberNodeOf(element.correspondingSetter);
    return setter != null && reachable.contains(setter);
  }

  bool _hasEntryPointPragma(Element element) => element.metadata.annotations
      .any((a) => a.toSource().contains(_entryPointPragma));

  static const _entryPointPragma = 'vm:entry-point';

  /// A member is reportable when it is private, or its enclosing type is not
  /// part of the public API surface (e.g. a `lib/src` class). Public members of
  /// public-API classes are never reportable — the same rule as for top-level
  /// public symbols.
  bool _memberReportable(CodeNode node, _PublicSurface surface) =>
      node.isPrivate || !surface.exposesMembersOf(node.owner);

  /// Members that take part in an inheritance relationship and so may be
  /// reached through dynamic dispatch: anything carrying an inheritance-signal
  /// annotation, any member overriding a supertype member, and (the reverse)
  /// any member overridden by a subtype member.
  Set<CodeNode> _inheritanceParticipants(CodeGraph graph) {
    final participants = <CodeNode>{};
    for (final node in graph.memberNodes) {
      final element = node.element;
      if (_hasInheritanceAnnotation(element)) participants.add(node);

      final enclosing = element.enclosingElement;
      final name = element.name;
      if (enclosing is! InterfaceElement || name == null) continue;

      for (final supertype in enclosing.allSupertypes) {
        final superMember = _lookupMember(supertype.element, name, element);
        if (superMember == null) continue;
        // This member overrides a supertype member …
        participants.add(node);
        // … and (the reverse edge) the supertype member is overridden, so it
        // too must be kept even if nothing calls it directly.
        final superNode = graph.memberNodeOf(superMember);
        if (superNode != null) participants.add(superNode);
      }
    }
    return participants;
  }

  bool _hasInheritanceAnnotation(Element e) =>
      e.metadata.hasOverride ||
      e.metadata.hasProtected ||
      e.metadata.hasVisibleForTesting ||
      e.metadata.hasVisibleForOverriding ||
      e.metadata.hasMustBeOverridden;

  /// Looks up a member named [name] declared directly on [type], matching the
  /// kind of [reference] (method/getter/setter/field).
  Element? _lookupMember(
    InterfaceElement type,
    String name,
    Element reference,
  ) {
    if (reference is MethodElement) return type.getMethod(name);
    if (reference is GetterElement) return type.getGetter(name);
    if (reference is SetterElement) return type.getSetter(name);
    if (reference is FieldElement) {
      return type.getField(name) ?? type.getGetter(name);
    }
    return type.getMethod(name) ??
        type.getGetter(name) ??
        type.getSetter(name) ??
        type.getField(name);
  }

  String _describe(CodeNode node) {
    final element = node.element;
    if (element is TypeAliasElement) return 'typedef';
    if (element is EnumElement) return 'enum';
    if (element is MixinElement) return 'mixin';
    if (element is ExtensionTypeElement) return 'extension type';
    if (element is ExtensionElement) return 'extension';
    if (element is ClassElement) return 'class';
    if (element is PropertyAccessorElement ||
        element is TopLevelVariableElement) {
      return 'variable';
    }
    return 'function';
  }

  String _describeMember(CodeNode node) {
    final element = node.element;
    if (element is GetterElement) return 'getter';
    if (element is SetterElement) return 'setter';
    if (element is FieldElement) return 'field';
    return 'method';
  }
}

/// The types whose public members external code can call.
///
/// That is every type in the public API, plus every supertype of one: a
/// member declared on an unexported base class is still callable through an
/// exported subclass (`Request.isEmpty`, declared on an internal `Message`).
class _PublicSurface {
  _PublicSurface(CodeGraph graph) {
    for (final node in graph.nodes) {
      if (!node.isPublicApi && !graph.exportedApi.contains(node)) continue;
      _types.add(node.element);
      final element = node.element;
      if (element is! InterfaceElement) continue;
      _types.addAll(element.allSupertypes.map((type) => type.element));
    }
  }

  final Set<Element> _types = {};

  /// Whether the public members of the type behind [owner] are reachable
  /// from outside the package.
  bool exposesMembersOf(CodeNode? owner) =>
      owner != null && _types.contains(owner.element);
}
