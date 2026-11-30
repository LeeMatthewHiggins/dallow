import 'dart:io';

import 'package:yaml/yaml.dart';

abstract final class _Keys {
  static const projects = 'projects';
  static const name = 'name';
  static const slug = 'slug';
  static const repository = 'repository';
  static const ref = 'ref';
  static const analyze = 'analyze';
  static const recursive = 'recursive';
  static const pubGet = 'pub-get';
  static const pubTool = 'pub-tool';
  static const flutterSdk = 'flutter-sdk';
}

/// The tool that resolves a project's dependencies.
enum PubTool { dart, flutter }

/// An open-source project dallow is run against, pinned to one revision.
class ReferenceProject {
  const ReferenceProject({
    required this.name,
    required this.slug,
    required this.repository,
    required this.ref,
    this.analyzePath = currentDirectory,
    this.recursive = false,
    this.pubGetPaths = const [],
    this.pubTool = PubTool.dart,
    this.isFlutterSdk = false,
  });

  /// Reads one entry of the `projects:` list.
  factory ReferenceProject.fromYaml(YamlMap entry) {
    final analyzePath = entry[_Keys.analyze] as String? ?? currentDirectory;
    final pubGet = entry[_Keys.pubGet] as YamlList?;
    return ReferenceProject(
      name: _required(entry, _Keys.name),
      slug: _required(entry, _Keys.slug),
      repository: _required(entry, _Keys.repository),
      ref: _required(entry, _Keys.ref),
      analyzePath: analyzePath,
      recursive: entry[_Keys.recursive] as bool? ?? false,
      pubGetPaths: pubGet?.cast<String>().toList() ?? [analyzePath],
      pubTool: PubTool.values.byName(
        entry[_Keys.pubTool] as String? ?? PubTool.dart.name,
      ),
      isFlutterSdk: entry[_Keys.flutterSdk] as bool? ?? false,
    );
  }

  /// The path that stands for the checkout root.
  static const currentDirectory = '.';

  final String name;

  /// The file name of the project's page, without extension.
  final String slug;
  final String repository;

  /// A tag or a full commit SHA.
  final String ref;

  /// The directory to analyse, relative to the checkout.
  final String analyzePath;

  /// Whether every package under [analyzePath] is analysed.
  final bool recursive;

  /// The directories whose dependencies are resolved before analysis. A
  /// trailing `/*` stands for every package directly inside.
  final List<String> pubGetPaths;
  final PubTool pubTool;

  /// Whether the checkout is the Flutter SDK itself, so that `sdk: flutter`
  /// dependencies must resolve against it.
  final bool isFlutterSdk;

  /// Reads every project listed in the YAML file at [path].
  static List<ReferenceProject> load(String path) =>
      parse(File(path).readAsStringSync());

  /// Reads every project listed in the YAML [content].
  static List<ReferenceProject> parse(String content) {
    final document = loadYaml(content) as YamlMap;
    final entries = document[_Keys.projects] as YamlList;
    return [
      for (final entry in entries.cast<YamlMap>())
        ReferenceProject.fromYaml(entry),
    ];
  }

  static String _required(YamlMap entry, String key) {
    final value = entry[key];
    if (value is String && value.isNotEmpty) return value;
    throw FormatException("A project is missing its '$key'.");
  }
}
