import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:yaml/yaml.dart';

import '../killable_work.dart';

typedef _Texts = ({String path, String content, String? before});

/// Checking longer files takes too long for what it tells.
const int _maxLength = 500000;

/// YAML can be written so that its parser takes minutes.
const Duration _maxTime = Duration(seconds: 3);

/// A sentence about a syntax error in a JSON or YAML file that was not there
/// [before], or null. A file that cannot be checked has none.
Future<String?> syntaxProblem(
  String path,
  String content, {
  required CancelToken cancel,
  String? before,
}) async {
  if (!const {'json', 'yaml', 'yml'}.contains(_extensionOf(path)) ||
      content.trim().isEmpty ||
      content.length > _maxLength) {
    return null;
  }
  try {
    final problem = await runKillable(
      _check,
      (path: path, content: content, before: before),
      cancel: cancel,
      timeLimit: _maxTime,
    );
    return problem.isEmpty ? null : problem;
  } on TimeoutException {
    return null;
  } on IsolateWorkFailed {
    // Nested too deeply for the parser.
    return null;
  }
}

String _extensionOf(String path) => path.split('.').last.toLowerCase();

/// Empty when there is nothing to say.
String _check(_Texts texts) {
  final check = _extensionOf(texts.path) == 'json' ? _jsonError : _yamlError;
  final error = check(texts.content);
  if (error == null) return '';
  final before = texts.before;
  if (before != null && check(before) != null) return '';
  return 'Warning: ${texts.path} has a syntax error now: $error';
}

String? _jsonError(String text) {
  try {
    jsonDecode(text);
    return null;
  } on FormatException catch (error) {
    final offset = error.offset;
    final line = offset == null
        ? ''
        : ' (line ${'\n'.allMatches(text.substring(0, offset.clamp(0, text.length))).length + 1})';
    return '${error.message}$line';
  }
}

String? _yamlError(String text) {
  try {
    loadYamlStream(text);
    return null;
  } on YamlException catch (error) {
    return '${error.message}'
        '${error.span == null ? '' : ' (line ${error.span!.start.line + 1})'}';
  }
}
