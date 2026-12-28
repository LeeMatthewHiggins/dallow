import 'package:dallow/src/fix/line_patch.dart';
import 'package:yaml/yaml.dart';

final _aliasOrAnchor = RegExp(r'(?:^|[\s\[{,])[&*][\w-]+');

bool _canEdit(String source) =>
    LinePatch.supports(source) && !_aliasOrAnchor.hasMatch(source);

// YAML parsing expects decoded content without the UTF-8 marker. Keep
// the original text in LinePatch so it is written back unchanged.
String manifestContent(String source) =>
    source.startsWith('\ufeff') ? source.substring(1) : source;

/// Edit only plain, one-line version constraints. Leave hosted maps,
/// path dependencies, anchors, aliases and inline maps to manual review.
LinePatch manifestPatch(String source, Set<String> unused) {
  final patch = LinePatch('pubspec.yaml', source);
  if (unused.isEmpty || !_canEdit(source)) return patch;
  final root = loadYamlNode(manifestContent(source)) as YamlMap;
  final dependencies = root['dependencies'];
  if (dependencies is! YamlMap || dependencies.style != CollectionStyle.BLOCK) {
    return patch;
  }
  final header = root.nodes.keys
      .cast<YamlNode>()
      .firstWhere((key) => key.value == 'dependencies')
      .span
      .start
      .line;
  final original = patch.lines[header];
  if (!original.startsWith('dependencies:')) return patch;
  final names = _removable(root, dependencies, unused);
  var removed = 0;
  for (final key in dependencies.nodes.keys.cast<YamlNode>()) {
    final name = key.value;
    if (!names.contains(name)) continue;
    final value = dependencies.nodes[name]!;
    if (_removeEntry(patch, key, value)) removed++;
  }
  if (removed == dependencies.length) {
    patch.replace(
      header,
      original.replaceFirst('dependencies:', 'dependencies: {}'),
    );
  }
  return patch;
}

bool _removeEntry(LinePatch patch, YamlNode key, YamlNode value) {
  if (value is! YamlScalar || value.value is! String) return false;
  final line = key.span.start.line;
  if (line != value.span.end.line) return false;
  final original = patch.lines[line];
  if (!original.trimLeft().startsWith('${key.value}:')) return false;
  if (original.contains('&') || original.contains('*')) return false;
  final comment = original.indexOf('#', value.span.end.column);
  final indent = original.substring(0, key.span.start.column);
  patch.replace(
    line,
    comment < 0 ? '' : '$indent${original.substring(comment)}',
  );
  return true;
}

// Flutter plugins endorse platform packages through default_package.
// Overrides and other manifest configuration can also name dependencies.
Set<String> _removable(YamlMap root, YamlMap dependencies, Set<String> unused) {
  final names = {...unused};
  for (final entry in root.entries) {
    if (entry.key != 'dependencies') _protect(entry.value, names);
  }
  // Keep the base plugin if a retained platform implementation relies on
  // it. Removing just the base would make that implementation look unused
  // on the next run.
  final retained = dependencies.keys.whereType<String>().toSet()
    ..removeAll(names);
  names.removeWhere(
    (name) => retained.any((dep) => dep.startsWith('${name}_')),
  );
  return names;
}

void _protect(Object? node, Set<String> names) {
  switch (node) {
    case String():
      names.remove(node);
    case YamlMap():
      for (final entry in node.entries) {
        names.remove(entry.key);
        _protect(entry.value, names);
      }
    case YamlList():
      for (final item in node) {
        _protect(item, names);
      }
  }
}
