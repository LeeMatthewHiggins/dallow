import 'dart:convert';
import 'dart:io';

import 'package:dallow/src/gate/finding_filter.dart';
import 'package:dallow/src/workspace/package_discovery.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Selects members by package name or workspace-relative path, then restricts
/// the result to packages owning a file in [changedFiles], when provided.
/// Throws [GateException] if [patterns] are invalid or match no members.
/// An empty diff or one with no selected members yields no packages.
WorkspaceDiscovery selectWorkspace(
  String root,
  WorkspaceDiscovery discovery, {
  List<String> patterns = const [],
  Set<String>? changedFiles,
}) {
  if (patterns.isEmpty && changedFiles == null) return discovery;
  final filters = _Patterns(patterns);
  final members = discovery.packageRoots;
  final selected = <String>[];
  final available = <String>[];
  for (final dir in members) {
    final path = p.split(p.relative(dir, from: root)).join('/');
    final name = _packageName(dir) ?? path;
    available.add(name == path ? path : '$name ($path)');
    if (filters.accepts(name, path)) selected.add(dir);
  }
  if (selected.isEmpty) {
    throw GateException(
      'No members matched. Available packages: ${available.join(', ')}.',
    );
  }
  if (changedFiles != null) {
    final owners = _owners(p.absolute(root), members.toSet(), changedFiles);
    selected.retainWhere(owners.contains);
  }
  return WorkspaceDiscovery(discovery.strategy, selected);
}

class _Patterns {
  _Patterns(List<String> patterns) {
    for (final pattern in patterns) {
      final negative = pattern.startsWith('!');
      final value = negative ? pattern.substring(1) : pattern;
      (negative ? exclude : include).add(_glob(value));
    }
  }

  final include = <Glob>[];
  final exclude = <Glob>[];

  bool accepts(String name, String path) {
    bool matches(Glob glob) => glob.matches(name) || glob.matches(path);
    return (include.isEmpty || include.any(matches)) && !exclude.any(matches);
  }
}

Glob _glob(String pattern) {
  if (pattern.isEmpty) throw const GateException('Empty --workspace pattern.');
  try {
    return Glob(pattern, context: p.posix);
  } on FormatException catch (error) {
    throw GateException('Invalid --workspace "$pattern": ${error.message}');
  }
}

String? _packageName(String dir) {
  final bytes = File(p.join(dir, 'pubspec.yaml')).readAsBytesSync();
  try {
    final yaml = loadYaml(utf8.decode(bytes));
    if (yaml case {'name': final String name}) return name;
  } on FormatException {
    // A broken manifest stays selectable by path for the dependency check.
    return null;
  }
  return null;
}

const _sharedFiles = {'dallow.yaml', 'analysis_options.yaml', 'pubspec.yaml'};

/// Root configuration can affect every member. Otherwise, only the nearest
/// member owns a changed file, even when it sits inside another package.
Set<String> _owners(String root, Set<String> members, Set<String> files) {
  if (files.any(_sharedFiles.contains)) return members;
  final owners = <String>{};
  for (final file in files) {
    var dir = p.dirname(p.normalize(p.join(root, file)));
    while (p.isWithin(root, dir) || p.equals(root, dir)) {
      if (members.contains(dir)) {
        owners.add(dir);
        break;
      }
      if (p.equals(root, dir)) break;
      dir = p.dirname(dir);
    }
  }
  return owners;
}
