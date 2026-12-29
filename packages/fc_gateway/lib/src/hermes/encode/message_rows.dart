import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'media_paths.dart';
import 'turn_errors.dart';

/// Text of [message] as people see it, with a line for each file. Models put
/// spaces and empty lines around what they say; people type them on purpose.
String messageText(MessageRecord message) {
  final text = message.displayText ?? message.text;
  return withFileLines(message.role == 'assistant' ? text.trim() : text, [
    for (final part in message.media) _fileLine(part),
  ]);
}

/// [text] followed by [files], the way Hermes shows files of a message.
String withFileLines(String text, List<String> files) => files.isEmpty
    ? text
    : text.isEmpty
    ? files.join('\n')
    : '$text\n\n${files.join('\n')}';

String _fileLine(MediaPart part) =>
    MediaPaths.reference(MediaPaths.ofPart(part), isImage: part.isImage);

/// The kinds Hermes clients draw in a special way. Ours have the same names;
/// the rest are plain messages to them.
String? _displayKind(MessageRecord message) => switch (message.displayKind) {
  'hidden' || 'compaction' => 'hidden',
  final kind? when _sharedKinds.contains(kind) => kind,
  _ => null,
};

const Set<String> _sharedKinds = {'steer', 'failed_turn'};

/// Whether people are meant to see [message].
bool isShown(MessageRecord message) => _displayKind(message) != 'hidden';

JsonMap? _displayMetadata(
  MessageRecord message,
  List<ProviderView> providers,
  Phrases say,
) {
  if (message.displayKind == 'failed_turn') {
    return storedFailure(message, providers: providers);
  }
  final submission = message.submissionId;
  if (submission != null) {
    return {'submission_id': submission, 'presentation': 'user'};
  }
  // Ours: the messenger the answer is for does not have it, the pictures from the
  // web that can be loaded without asking, and how an answer that did not come to
  // be as usual did.
  final data = {
    if (message.finish == 'interrupted') 'interrupted': true,
    for (final key in const [
      'delivery',
      'pictures',
      'model',
      'stands_in_for',
      'effort',
    ])
      key: ?message.displayData[key],
    'runtime_footer': ?standInLine(StandIn.of(message), say),
  };
  return data.isEmpty ? null : data;
}

/// What stands below an answer about the model that gave it. Hermes has the
/// place for it, and clients neither copy nor read it aloud. Null when it was
/// the chosen one, or when the user knows already.
String? standInLine(StandIn? standIn, Phrases say) =>
    standIn == null || !standIn.isNews ? null : standIn.describe(say);

/// How an answer ended, in the words of the OpenAI API, which Hermes stores.
String? finishWord(String? finish) => switch (finish) {
  'toolCalls' => 'tool_calls',
  'contentFilter' => 'content_filter',
  _ => finish,
};

/// A stored message, as `session.resume` and `GET /api/sessions/{id}/messages`
/// return it. `turn_id` and `is_error` are ours: a client that finds them does
/// not have to guess where a turn ends and which tools have failed. A failure
/// names its provider as [providers] does.
JsonMap messageRow(
  MessageRecord message, {
  required Phrases say,
  List<ProviderView> providers = const [],
}) => withoutNulls({
  'id': message.id,
  'row_id': message.id,
  'role': message.role,
  'content': messageText(message),
  'timestamp': message.at.epochSeconds,
  'tool_calls': message.toolCalls.isEmpty
      ? null
      : [
          for (final call in message.toolCalls)
            {
              'id': call.id,
              'type': 'function',
              'function': {'name': call.name, 'arguments': call.argumentsJson},
            },
        ],
  'tool_call_id': message.toolCallId,
  'tool_name': message.toolName,
  'is_error': message.isError ? true : null,
  'turn_id': message.turnId,
  'reasoning': message.reasoning,
  'finish_reason': finishWord(message.finish),
  'display_kind': _displayKind(message),
  'display_metadata': _displayMetadata(message, providers, say),
  'row_kind': message.displayKind == 'compaction' ? 'compaction' : null,
  'active': message.isActive ? null : false,
  'compacted': message.isCompacted ? true : null,
});

/// [message] as `GET /api/sessions/{id}/messages` lists it: a row with every
/// column, also the empty ones, and flags as numbers. Clients in languages with
/// types were written after what Hermes answers and miss a column that is not
/// there.
JsonMap storedMessageRow(
  MessageRecord message,
  String sessionId,
  List<ProviderView> providers,
  Phrases say,
) => {
  'session_id': sessionId,
  for (final column in _columns) column: null,
  ...messageRow(message, providers: providers, say: say),
  'observed': 0,
  'active': message.isActive ? 1 : 0,
  'compacted': message.isCompacted ? 1 : 0,
};

const List<String> _columns = [
  'tool_call_id',
  'tool_calls',
  'tool_name',
  'token_count',
  'finish_reason',
  'reasoning',
  'display_kind',
  'display_metadata',
];

/// [messages] ready to draw: one row per bubble or tool call, without what
/// people are not meant to see. Tool rows carry the arguments of their call,
/// which is looked up in [earlier] and among the messages before them.
List<JsonMap> displayRows(
  Iterable<MessageRecord> messages, {
  required Phrases say,
  Iterable<MessageRecord> earlier = const [],
  List<ProviderView> providers = const [],
}) {
  final calls = <String, ToolCallPart>{
    for (final message in earlier)
      for (final call in message.toolCalls) call.id: call,
  };
  final rows = <JsonMap>[];
  for (final message in messages) {
    for (final call in message.toolCalls) {
      calls[call.id] = call;
    }
    final row = message.role == 'tool'
        ? _toolRow(message, calls[message.toolCallId])
        : _bubbleRow(message, providers, say);
    if (row != null) rows.add(row);
  }
  return rows;
}

JsonMap? _bubbleRow(
  MessageRecord message,
  List<ProviderView> providers,
  Phrases say,
) {
  if (!isShown(message)) return null;
  final text = messageText(message);
  if (text.trim().isEmpty && (message.reasoning ?? '').isEmpty) return null;
  return withoutNulls({
    'role': message.role,
    'text': text,
    'timestamp': message.at.epochSeconds,
    'row_id': message.id,
    'reasoning': message.reasoning,
    'display_kind': _displayKind(message),
    'display_metadata': _displayMetadata(message, providers, say),
  });
}

/// Tools whose cards show the result, not only the call.
const Set<String> _showsResult = {
  'write_file',
  'patch',
  'skill_manage',
  'clarify',
};

JsonMap _toolRow(MessageRecord message, ToolCallPart? call) {
  final name = call?.name ?? message.toolName ?? 'tool';
  final arguments = _argumentsOf(call);
  return withoutNulls({
    'role': 'tool',
    'name': name,
    'context': callContext(arguments),
    'content': _showsResult.contains(name) ? message.text : null,
    'tool_call_id': message.toolCallId,
    'timestamp': message.at.epochSeconds,
    'args': arguments.isEmpty ? null : arguments,
  });
}

JsonMap _argumentsOf(ToolCallPart? call) => call == null
    ? const {}
    : tryDecodeJsonObject(call.argumentsJson) ?? const {};

/// A preview of at most 80 characters: the argument that says most about the
/// call.
String callContext(JsonMap arguments) {
  const telling = [
    'command',
    'path',
    'query',
    'url',
    'question',
    'text',
    'name',
    'goal',
  ];
  for (final key in telling) {
    if (arguments[key] case final String value when value.trim().isNotEmpty) {
      return _short(value);
    }
  }
  final asked = arguments.objects('questions').firstOrNull?.str('question');
  return switch (asked ?? arguments.values.whereType<String>().firstOrNull) {
    final String value => _short(value),
    null => '',
  };
}

String _short(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length <= 80 ? line : '${line.substring(0, 77)}...';
}
