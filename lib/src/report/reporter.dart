import 'dart:convert';

import 'package:dallow/src/checks/duplication_check.dart';
import 'package:dallow/src/checks/hotspots.dart';
import 'package:dallow/src/finding.dart';
import 'package:dallow/src/report/code_climate_reporter.dart';
import 'package:dallow/src/report/github_annotations_reporter.dart';
import 'package:dallow/src/report/sarif_reporter.dart';

/// The rendering format for a run's [Finding] list.
enum ReportFormat {
  console,
  json,
  markdown,
  sarif,
  githubAnnotations,
  codeclimate;

  /// Value accepted by the CLI's `--format` option.
  String get flag => this == githubAnnotations ? 'github-annotations' : name;

  bool get supportsHotspots => const {console, json, markdown}.contains(this);
}

/// Renders findings in the requested [ReportFormat].
abstract class Reporter {
  factory Reporter(
    ReportFormat format, {
    List<Hotspot>? hotspots,
    DuplicationStats? duplication,
  }) {
    if (hotspots != null) {
      if (!format.supportsHotspots) {
        throw ArgumentError('Unsupported hotspot format: ${format.flag}');
      }
      return format == ReportFormat.json
          ? _JsonReporter(duplication, hotspots)
          : _HotspotReporter(format, hotspots);
    }
    switch (format) {
      case ReportFormat.console:
        return _ConsoleReporter(duplication);
      case ReportFormat.json:
        return _JsonReporter(duplication);
      case ReportFormat.markdown:
        return const _MarkdownReporter();
      case ReportFormat.sarif:
        return _ExternalReporter(const SarifReporter().render);
      case ReportFormat.githubAnnotations:
        return _ExternalReporter(const GitHubAnnotationsReporter().render);
      case ReportFormat.codeclimate:
        return _ExternalReporter(const CodeClimateReporter().render);
    }
  }

  String render(List<Finding> findings);
}

class _ExternalReporter implements Reporter {
  const _ExternalReporter(this._render);

  final String Function(List<Finding>) _render;

  @override
  String render(List<Finding> findings) => _render(findings);
}

class _ConsoleReporter implements Reporter {
  const _ConsoleReporter(this.duplication);

  final DuplicationStats? duplication;

  @override
  String render(List<Finding> findings) {
    if (findings.isEmpty && duplication == null) return 'No findings. Clean.';

    final buffer = StringBuffer();
    for (final finding in findings) {
      final location = _location(finding);
      buffer.writeln(
        '${finding.severity.label.toUpperCase().padRight(7)} '
        '[${finding.kind.id}] $location${finding.message}',
      );
    }
    buffer.write(_summary(findings));
    if (duplication case final stats?) {
      buffer.write(
        ' Duplication: ${stats.percent.toStringAsFixed(2)}% '
        '(${stats.duplicatedTokens}/${stats.scannedTokens} tokens).',
      );
    }
    return buffer.toString();
  }

  String _location(Finding finding) {
    final package = finding.package != null ? '${finding.package}: ' : '';
    if (finding.file == null) return package;
    final line = finding.line != null ? ':${finding.line}' : '';
    return '$package${finding.file}$line  ';
  }
}

class _JsonReporter implements Reporter {
  const _JsonReporter(this.duplication, [this.hotspots]);

  final List<Hotspot>? hotspots;

  final DuplicationStats? duplication;

  @override
  String render(List<Finding> findings) {
    final counts = _counts(findings);
    return const JsonEncoder.withIndent('  ').convert({
      'summary': {
        'total': findings.length,
        'error': counts[Severity.error],
        'warning': counts[Severity.warning],
        'info': counts[Severity.info],
        if (duplication case final stats?) ...{
          'duplicationPercent': stats.percent,
          'duplicatedTokens': stats.duplicatedTokens,
          'scannedTokens': stats.scannedTokens,
        },
      },
      'findings': findings.map((f) => f.toJson()).toList(),
      if (hotspots != null) 'hotspots': hotspots,
    });
  }
}

class _HotspotReporter implements Reporter {
  const _HotspotReporter(this.format, this.rows);

  final ReportFormat format;
  final List<Hotspot> rows;

  @override
  String render(List<Finding> findings) {
    final report = Reporter(format).render(findings);
    final markdown = format == ReportFormat.markdown;
    final buffer = StringBuffer(report.trimRight())
      ..writeln()
      ..writeln()
      ..writeln(markdown ? '## Hotspots' : 'Hotspots');
    if (rows.isEmpty) {
      buffer.write('No files matched the history and complexity filters.');
      return buffer.toString();
    }
    if (markdown) {
      buffer
        ..writeln()
        ..writeln('| File | Commits | Complexity | Score |')
        ..writeln('| --- | ---: | ---: | ---: |');
    }
    for (final row in rows) {
      final file = row.file.replaceAll('\n', r'\n').replaceAll('\r', r'\r');
      buffer.writeln(
        markdown
            ? '| `${file.replaceAll('|', r'\|')}` | ${row.commits} | '
                  '${row.complexity} | ${row.score} |'
            : '${row.score}  $file  '
                  '(${row.commits} commits × ${row.complexity} complexity)',
      );
    }
    return buffer.toString().trimRight();
  }
}

class _MarkdownReporter implements Reporter {
  const _MarkdownReporter();

  @override
  String render(List<Finding> findings) {
    final buffer = StringBuffer('# dallow report\n\n');
    if (findings.isEmpty) {
      buffer.write('No findings. Clean.\n');
      return buffer.toString();
    }

    buffer
      ..writeln('| Severity | Check | Location | Message |')
      ..writeln('| --- | --- | --- | --- |');
    for (final finding in findings) {
      final line = finding.line != null ? ':${finding.line}' : '';
      final file = finding.file != null ? '`${finding.file}$line`' : '';
      final package = finding.package != null ? '`${finding.package}`' : '';
      final location = [
        package,
        file,
      ].where((part) => part.isNotEmpty).join(' ');
      buffer.writeln(
        '| ${finding.severity.label} | ${finding.kind.id} | $location | '
        '${finding.message} |',
      );
    }
    buffer
      ..writeln()
      ..writeln(_summary(findings));
    return buffer.toString();
  }
}

Map<Severity, int> _counts(List<Finding> findings) {
  final counts = {for (final s in Severity.values) s: 0};
  for (final finding in findings) {
    counts[finding.severity] = counts[finding.severity]! + 1;
  }
  return counts;
}

String _summary(List<Finding> findings) {
  final counts = _counts(findings);
  return '${findings.length} findings '
      '(${counts[Severity.error]} errors, '
      '${counts[Severity.warning]} warnings, '
      '${counts[Severity.info]} info).';
}
