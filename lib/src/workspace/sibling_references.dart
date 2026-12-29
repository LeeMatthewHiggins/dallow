import 'package:analyzer/dart/element/element.dart';
import 'package:dallow/src/graph/code_graph.dart';
import 'package:path/path.dart' as p;

// Elements from different analyzer sessions have different identities.
// Match the exact declaration, including the source fragment of a part.
typedef _Declaration = (String path, int offset);

/// Shares only declaration locations across packages, allowing the analyzer
/// to release each member's graph before loading the next one.
class SiblingReferences {
  SiblingReferences(this.root);

  final String root;
  final _used = <_Declaration>{};
  final _unreachable = <_Declaration, String>{};

  /// Packages with a previously unreachable symbol used by a later member.
  final revisit = <String>{};

  /// A reference outside the current graph, including a field read via a
  /// synthetic getter or a method of an instantiated generic class.
  void record(Element element, {required bool exported}) {
    if (element.library?.isInSdk ?? true) return;
    final target = _declarationOf(element);
    final key = _key(target);
    if (key == null || !p.isWithin(root, key.$1)) return;

    _add(key);
    final owner = target.enclosingElement;
    if (owner is InstanceElement) _add(_key(owner));
    if (exported && target is InstanceElement) _exposeApi(target);
  }

  void _exposeApi(InstanceElement target) {
    _exposeMembers(target);
    // A public re-export exposes inherited API even if a show clause
    // excludes the base class.
    if (target is InterfaceElement) {
      for (final type in target.allSupertypes) {
        if (!type.element.library.isInSdk) _exposeMembers(type.element);
      }
    }
  }

  void _exposeMembers(InstanceElement type) {
    for (final member in type.children.where((e) => e.isPublic)) {
      _add(_key(member));
    }
  }

  Element _declarationOf(Element element) {
    var target = element.baseElement;
    if (target is PropertyAccessorElement && !target.isOriginDeclaration) {
      target = target.variable;
    }
    if (target is ConstructorElement) target = target.enclosingElement;
    return target;
  }

  _Declaration? _key(Element element) {
    final fragment = element.firstFragment;
    final path = fragment.libraryFragment?.source.fullName;
    final offset = fragment.nameOffset;
    if (path == null || offset == null) return null;
    return (path, offset);
  }

  void _add(_Declaration? key) {
    if (key == null || !_used.add(key)) return;
    final package = _unreachable.remove(key);
    if (package != null) revisit.add(package);
  }

  Iterable<CodeNode> roots(CodeGraph graph) => graph.nodes
      .followedBy(graph.memberNodes)
      .where(
        (node) => _used.contains(_key(node.element)),
      );

  /// Watch only nodes for which a later reference can change a finding.
  void watch(CodeGraph graph, Set<CodeNode> reachable) {
    for (final node in graph.nodes.followedBy(graph.memberNodes)) {
      if (reachable.contains(node)) continue;
      final key = _key(node.element);
      if (key != null) _unreachable[key] = graph.rootPath;
    }
  }
}
