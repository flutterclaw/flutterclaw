import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:html/parser.dart' as html;

import '../net/safe_http.dart';
import '../tool_failure.dart';
import 'search_problem.dart';

const int _maxBytes = 2 * 1024 * 1024;

/// The answer of a search service as text. All of them write UTF-8.
Future<String> readSearchAnswer(SafeHttpResponse response) async {
  final (:bytes, wasCut: _) = await response.read(maxBytes: _maxBytes);
  return utf8.decode(bytes, allowMalformed: true);
}

/// Reads a JSON answer. [service] is named when the key is refused.
Future<JsonMap> readSearchJson(
  SafeHttpResponse response,
  String service,
) async {
  final text = await readSearchAnswer(response);
  switch (response.status) {
    case 401 || 403:
      throw ToolFailure(
        '$service refused the key. The user can enter a new one in the web '
        'search settings.',
        wasExecuted: true,
        problem: SearchProblem.keyRefused.name,
      );
    case 429 || 432 || 433:
      throw ToolFailure(
        'The limit of the $service account is reached. Try again later or ask '
        'the user to choose another search service.',
        wasExecuted: true,
        problem: SearchProblem.limitReached.name,
      );
    case >= 400:
      throw ToolFailure(
        '$service answered with an error (${response.status}).',
        wasExecuted: true,
        problem: SearchProblem.badAnswer.name,
      );
  }
  return tryDecodeJsonObject(text) ??
      (throw ToolFailure(
        '$service sent an answer that is not JSON.',
        wasExecuted: true,
        problem: SearchProblem.badAnswer.name,
      ));
}

/// Snippets come with markup for the matching words.
String plainSnippet(String? text) => text == null || text.isEmpty
    ? ''
    : (html.parseFragment(text).text ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
