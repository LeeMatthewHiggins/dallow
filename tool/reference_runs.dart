import 'dart:io';

import 'package:args/args.dart';
import 'package:dallow/dallow.dart';
import 'package:path/path.dart' as p;

import 'reference_runs/checkout.dart';
import 'reference_runs/project.dart';
import 'reference_runs/project_run.dart';
import 'reference_runs/report.dart';

abstract final class _Options {
  static const projects = 'projects';
  static const workDirectory = 'work-dir';
  static const output = 'output';
  static const only = 'only';
  static const help = 'help';
}

abstract final class _Defaults {
  static const projects = 'tool/reference_runs/projects.yaml';
  static const output = 'doc';
  static const summaryPage = 'open-source-runs.md';
  static const dartExtension = '.dart';
  static const skippedDirectories = {'.dart_tool', '.git', 'build'};
}

/// Runs dallow against the pinned open-source projects and writes the results
/// as Markdown pages.
///
/// ```sh
/// dart run tool/reference_runs.dart --work-dir /tmp/dallow-reference
/// ```
Future<void> main(List<String> arguments) async {
  final parser = _argParser();
  final options = parser.parse(arguments);
  if (options[_Options.help] as bool) {
    stdout.writeln(parser.usage);
    return;
  }

  final only = options[_Options.only] as List<String>;
  final projects = ReferenceProject.load(
    options[_Options.projects] as String,
  ).where((project) => only.isEmpty || only.contains(project.slug)).toList();
  final workDirectory =
      options[_Options.workDirectory] as String? ??
      Directory.systemTemp.createTempSync('dallow_reference_').path;

  final runs = <ProjectRun>[];
  for (final project in projects) {
    stderr.writeln('${project.name}: preparing ${project.ref}');
    runs.add(await _run(Checkout(project, workDirectory: workDirectory)));
  }
  _write(runs, options[_Options.output] as String);
}

ArgParser _argParser() => ArgParser()
  ..addOption(
    _Options.projects,
    defaultsTo: _Defaults.projects,
    help: 'The YAML file listing the projects to run against.',
  )
  ..addOption(
    _Options.workDirectory,
    help:
        'Where projects are checked out. An existing checkout is reused. '
        'Defaults to a new temporary directory.',
  )
  ..addOption(
    _Options.output,
    defaultsTo: _Defaults.output,
    help: 'The directory the pages are written to.',
  )
  ..addMultiOption(
    _Options.only,
    help: 'Run only the projects with these slugs.',
  )
  ..addFlag(_Options.help, abbr: 'h', negatable: false);

Future<ProjectRun> _run(Checkout checkout) async {
  final project = checkout.project;
  final revision = await checkout.prepare();

  stderr.writeln('${project.name}: analysing');
  final stopwatch = Stopwatch()..start();
  final findings = project.recursive
      ? await analyzeWorkspace(
          checkout.analyzeDirectory,
          config: DallowConfig.defaults,
          ignores: IgnoreMode.raw,
        )
      : await analyze(
          checkout.analyzeDirectory,
          config: DallowConfig.defaults,
          ignores: IgnoreMode.raw,
        );
  stopwatch.stop();

  return ProjectRun(
    project: project,
    revision: revision,
    dartLines: _dartLinesUnder(Directory(checkout.analyzeDirectory)),
    elapsed: stopwatch.elapsed,
    findings: findings,
  );
}

int _dartLinesUnder(Directory directory) {
  var lines = 0;
  for (final entry in directory.listSync(followLinks: false)) {
    final name = p.basename(entry.path);
    if (entry is Directory && !_Defaults.skippedDirectories.contains(name)) {
      lines += _dartLinesUnder(entry);
    }
    if (entry is File && name.endsWith(_Defaults.dartExtension)) {
      lines += entry.readAsLinesSync().length;
    }
  }
  return lines;
}

void _write(List<ProjectRun> runs, String output) {
  Directory(output).createSync(recursive: true);
  final report = RunReport(
    dallowVersion: dallowVersion,
    environment:
        '${Platform.isMacOS ? 'macOS' : Platform.operatingSystem} '
        'with Dart '
        '${Platform.version.split(' ').first}',
  );
  File(
    p.join(output, _Defaults.summaryPage),
  ).writeAsStringSync(report.summaryPage(runs));
  for (final run in runs) {
    File(p.join(output, RunReport.pagePath(run)))
      ..createSync(recursive: true)
      ..writeAsStringSync(report.projectPage(run));
  }
  stderr.writeln('Wrote ${runs.length + 1} pages to $output');
}
