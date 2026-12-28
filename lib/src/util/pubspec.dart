import 'dart:convert';
import 'dart:io';

import 'package:checked_yaml/checked_yaml.dart';
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:yaml/yaml.dart';

/// Read bytes separately so an encoding problem is a malformed manifest,
/// while permission and other file access errors still reach the caller.
Pubspec readPubspec(File file) {
  final bytes = file.readAsBytesSync();
  final String source;
  try {
    source = utf8.decode(bytes);
  } on FormatException catch (error) {
    throw ParsedYamlException.fromYamlException(
      YamlException('Invalid UTF-8 at byte offset ${error.offset}.', null),
    );
  }
  return Pubspec.parse(source);
}
