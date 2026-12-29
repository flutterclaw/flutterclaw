/// What a use of a tool was about and what came of it, read from its arguments
/// and its result.
///
/// Live events and stored rows go through the same functions, because the same
/// call has to look the same whichever way it arrived.
library;

import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/files.dart';
import '../api/timeline.dart';
import 'file_types.dart';
import 'message_texts.dart';

/// More than this of an output is not kept. The whole of it stays on the
/// machine.
const int maxOutput = 16 * 1024;

/// The tool that calls others: what matters is what it called.
const String _wrapper = 'tool_call';

final RegExp _isRandom = RegExp(
  r'^(?=.*\d)(?!.*[^a-zA-Z0-9]\d{1,3}$).{12,}$',
  dotAll: true,
);

/// Whether no other call has [callId]. Some models only number their calls and
/// start again in every answer.
bool isUniqueCall(String callId) => _isRandom.hasMatch(callId);

/// Names and arguments of a call, without the wrapper around it.
({String name, JsonMap arguments}) unwrapCall(String name, JsonMap arguments) {
  if (name != _wrapper) return (name: name, arguments: arguments);
  final calls = arguments.objects('calls');
  if (calls.length != 1) return (name: name, arguments: arguments);
  return (
    name: calls.single.text('name') ?? name,
    arguments: calls.single.object('arguments') ?? const {},
  );
}

/// The arguments that say best what a call is about, the most telling first.
const List<String> _telling = [
  'command',
  'path',
  'file_path',
  'url',
  'query',
  'pattern',
  'goal',
  'question',
  'title',
  'name',
  'text',
  'prompt',
];

/// What a call is about in one short line, or [said] when its arguments do not
/// tell.
String? targetOf(JsonMap arguments, {String? said}) {
  for (final key in _telling) {
    if (arguments[key] case final String value when value.trim().isNotEmpty) {
      return _line(value);
    }
  }
  if (arguments['urls'] case [final String url, ...]) return _line(url);
  if (arguments.objects('questions').firstOrNull case final first?) {
    if (first.text('question') case final question?) return _line(question);
  }
  // The machine does not store its own words for it, so they only count when
  // it says nothing else.
  if (arguments.isNotEmpty || said == null || said.trim().isEmpty) return null;
  return _line(said);
}

String _line(String text) {
  // Only the beginning can matter, and an argument can be a whole file.
  final head = text.length > 400 ? text.substring(0, 400) : text;
  final line = head.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length <= 160 ? line : '${line.substring(0, 159)}…';
}

/// What a result says.
final class ToolResultFacts {
  const ToolResultFacts({
    required this.state,
    this.output,
    this.isOutputCut = false,
    this.diff,
    this.files = const [],
    this.todos,
    this.helpers = const [],
  });

  final StepState state;
  final String? output;
  final bool isOutputCut;
  final String? diff;
  final List<ChatFile> files;
  final List<TodoEntry>? todos;

  /// Results of delegated tasks, by position.
  final List<JsonMap> helpers;

  /// With [file], unless it is there already.
  ToolResultFacts withFile(ChatFile file) =>
      files.any((known) => known.id == file.id)
      ? this
      : ToolResultFacts(
          state: state,
          output: output,
          isOutputCut: isOutputCut,
          diff: diff,
          files: List.unmodifiable([...files, file]),
          todos: todos,
          helpers: helpers,
        );
}

/// Reads [result], the text the model got. [failed] is what an event says about
/// it; rows do not say it, so there it is read from the result.
ToolResultFacts readToolResult(
  String tool,
  String result, {
  required String anchor,
  required FileMaker file,
  bool failed = false,
  bool isCut = false,
}) {
  final json = result.startsWith('{') ? tryDecodeJsonObject(result) : null;
  final paths = <String>[...mediaPathsIn(result)];
  String? output;
  String? diff;
  if (json != null) {
    for (final key in const ['image_path', 'video_path', 'audio_path']) {
      if (json.text(key) case final path?) paths.add(path);
    }
    for (final key in const ['image', 'video', 'audio', 'file_path', 'path']) {
      final path = json.text(key);
      if (path != null && _isLocalMedia(path) && _makes(tool)) paths.add(path);
    }
    diff = json.text('diff');
    output = _outputOf(json);
  } else {
    output = (isCut ? _cutOutput(result) : null) ?? result;
  }
  final whole = output?.trimRight() ?? '';
  final files = [
    for (final path in {...paths}) file(path, anchor: anchor),
  ];
  return ToolResultFacts(
    state: _stateOf(tool, json, result, failed: failed),
    output: whole.isEmpty ? null : _head(whole, maxOutput),
    isOutputCut: isCut || whole.length > maxOutput,
    diff: diff,
    files: files.isEmpty ? const [] : List.unmodifiable(files),
    todos: _isTodoTool(tool) && json != null
        ? todosOf(json.objects('todos'))
        : null,
    helpers: tool == delegateTool && json != null
        ? json.objects('results')
        : const [],
  );
}

const String delegateTool = 'delegate_task';

/// Whether an agent only tidies up behind its answer with [tool]. When it has
/// nothing to add after that, what it said before was the answer.
bool isChore(String tool) => const {
  'memory',
  'todo_list',
  'skill_manage',
  'session_search',
}.contains(tool);

bool _isTodoTool(String tool) => tool == 'todo_list' || tool == 'todo';

/// Tools that read a picture name its path as well, but did not make it.
bool _makes(String tool) =>
    !tool.startsWith('read') && !tool.contains('analyze');

bool _isLocalMedia(String path) =>
    isMediaPath(path) &&
    !path.startsWith('http://') &&
    !path.startsWith('https://') &&
    !path.startsWith('data:');

String? _outputOf(JsonMap json) {
  for (final key in const ['output', 'content', 'matches_text', 'text']) {
    if (json[key] case final String value) {
      final error = json.text('error');
      return error == null || error == value
          ? value
          : value.isEmpty
          ? error
          : '$value\n$error';
    }
  }
  return json.text('error') ??
      json.text('message') ??
      const JsonEncoder.withIndent('  ').convert(json);
}

/// The readable part of a JSON result whose end is missing.
String? _cutOutput(String result) {
  final start = RegExp(r'^\{"(?:output|content)":\s*"').firstMatch(result);
  if (start == null) return null;
  var end = result.length;
  // An escape that was cut in the middle would make the string unreadable.
  final escape = result.lastIndexOf(r'\');
  if (escape >= end - 6) end = escape;
  final decoded = tryDecodeJsonObject(
    '{"text":"${result.substring(start.end, end)}"}',
  );
  return decoded?.str('text');
}

final RegExp _errorStart = RegExp(
  r'^\s*(?:error\b|\[error|\[?tool execution (?:failed|interrupted)|traceback)',
  caseSensitive: false,
);
final RegExp _neverRan = RegExp(
  r'^\s*\[?(?:tool (?:call|execution) (?:was )?(?:cancelled|canceled|skipped)|'
  r'skipped|cancelled|canceled|not (?:run|executed))',
  caseSensitive: false,
);

/// Our own server says it with a sentence, where Hermes has a status.
final RegExp _notAllowed = RegExp(
  r'^(?:The user did not allow|Nobody answered the request for approval|'
  r'The turn was stopped before|This action needs the approval)'
  r'[^.]*\bso (?:it|the action) was not done\.',
);

StepState _stateOf(
  String tool,
  JsonMap? json,
  String result, {
  required bool failed,
}) {
  if (json == null) {
    if (_neverRan.hasMatch(result) || _notAllowed.hasMatch(result)) {
      return StepState.skipped;
    }
    return failed || _errorStart.hasMatch(result)
        ? StepState.failed
        : StepState.done;
  }
  final status = json.str('status');
  if (status == 'blocked' || status == 'denied' || status == 'cancelled') {
    return StepState.skipped;
  }
  final error = json['error'];
  final hasError = error is String ? error.isNotEmpty : error is JsonMap;
  final exitCode = json.integer('exit_code');
  final isFailure =
      failed ||
      json.boolean('success') == false ||
      hasError ||
      (exitCode != null && exitCode != 0);
  return isFailure ? StepState.failed : StepState.done;
}

/// The list of an agent as the app shows it.
List<TodoEntry> todosOf(Iterable<JsonMap> rows) => List.unmodifiable([
  for (final row in rows)
    TodoEntry(
      text: row.str('content') ?? row.str('text') ?? '',
      state: todoStateOf(row.str('status')),
    ),
]);

TodoState todoStateOf(String? status) => switch (status) {
  'in_progress' || 'active' => TodoState.active,
  'completed' || 'done' => TodoState.done,
  'cancelled' || 'canceled' => TodoState.cancelled,
  _ => TodoState.open,
};

StepState helperStateOf(String? status) => switch (status) {
  'completed' || 'complete' || 'success' || 'done' => StepState.done,
  'failed' || 'error' || 'timeout' => StepState.failed,
  'interrupted' || 'cancelled' || 'canceled' || 'skipped' => StepState.skipped,
  _ => StepState.running,
};

/// The first [limit] units of [text], without half a character at the end.
String _head(String text, int limit) {
  if (text.length <= limit) return text;
  final isHalf = (text.codeUnitAt(limit - 1) & 0xfc00) == 0xd800;
  return text.substring(0, isHalf ? limit - 1 : limit);
}
