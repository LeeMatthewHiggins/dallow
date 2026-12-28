import 'package:dallow/src/config/dallow_config.dart';
import 'package:dallow/src/config/source_scope.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/graph/code_graph.dart';
import 'package:path/path.dart' as p;

/// Enforces package-local dependencies between configured zones.
class BoundaryCheck {
  const BoundaryCheck(this.policy, this.scope);

  final BoundaryConfig policy;
  final SourceScope scope;

  List<Finding> run(CodeGraph graph) {
    final zones = <String, String>{};
    final findings = <Finding>[];
    for (final path in graph.imports.keys) {
      final file = p.relative(path, from: graph.rootPath);
      final zone = policy.isFeatureFirst
          ? _featureZone(file)
          : scope.zoneFor(file);
      if (zone == null) {
        findings.add(
          Finding(
            kind: CheckKind.boundaryViolation,
            severity: Severity.warning,
            file: file,
            message: "File '$file' does not match any boundary zone.",
          ),
        );
      } else {
        zones[path] = zone;
      }
    }

    findings.addAll(_violations(graph, zones));
    // Generated and excluded files can still be the target of a forbidden
    // dependency. Only the source of a finding controls its visibility.
    return findings.where(scope.reportsFinding).toList()
      ..sort(compareFindingsByLocation);
  }

  Iterable<Finding> _violations(
    CodeGraph graph,
    Map<String, String> zones,
  ) sync* {
    // Unzoned files already have one finding per file. External libraries
    // have no entry in this package's zone map.
    for (final site in graph.importSites) {
      final from = zones[site.source];
      final to = zones[site.target];
      if (from == null || to == null || from == to) continue;
      final target = p.relative(site.target, from: graph.rootPath);
      if (_allows(from, to, target)) continue;
      yield Finding(
        kind: CheckKind.boundaryViolation,
        severity: Severity.warning,
        file: p.relative(site.source, from: graph.rootPath),
        line: site.line,
        message: "Zone '$from' cannot depend on '$target' in zone '$to'.",
      );
    }
  }

  static const _shared = 'shared';

  String? _featureZone(String file) => switch (p.split(file)) {
    ['lib', _shared, ..., _] => _shared,
    ['lib', 'features', final name, ..., _] => 'features/$name',
    _ => null,
  };

  bool _allows(String from, String to, String target) {
    if (!policy.isFeatureFirst) {
      return policy.rules[from]?.contains(to) ?? false;
    }
    if (to == _shared) return true;
    if (from == _shared) return false;
    return !p.isWithin(p.join('lib', to, 'src'), target);
  }
}
