import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'media_paths.dart';
import 'message_rows.dart';
import 'turn_errors.dart';

/// A prompt longer than this is not repeated in `message.start`; clients read
/// it from the transcript.
const int maxPromptEcho = 65536;

/// More of a tool's arguments or result than this stays in the transcript.
const int maxToolText = 64 << 10;

/// `message.start`. A turn nobody typed shows no message. The number of the row
/// is ours: a turn can go on after others had their say, and then its message is
/// further up. As in Hermes, pictures stand beside the text and other files in
/// it: a terminal shows only the text.
JsonMap startPayload(TurnStarted turn) {
  if (turn.isHidden) return {'turn_id': turn.turnId};
  final isLong = turn.text.length > maxPromptEcho;
  final (pictures, files) = (<String>[], <String>[]);
  for (final file in turn.attachments) {
    final isImage = file.mimeType.startsWith('image/');
    (isImage ? pictures : files).add(
      MediaPaths.reference(MediaPaths.ofAttachment(file), isImage: isImage),
    );
  }
  return {
    'user_submission_id': turn.submissionId,
    'user_row_id': ?turn.userMessageId,
    'user_text': isLong ? '' : withFileLines(turn.text, files),
    if (isLong) 'user_prompt_deferred': true,
    if (pictures.isNotEmpty) 'user_attachment_refs': pictures,
    'turn_id': turn.turnId,
  };
}

/// `message.interim`: a piece of the reply that will not change any more, in
/// the words that are stored of it.
JsonMap interimPayload(SegmentSealed sealed) => {
  'text': sealed.text.trim(),
  'already_streamed': true,
  'turn_id': sealed.turnId,
  'segment': sealed.segment,
};

/// `tool.start`.
JsonMap toolStartPayload(ToolStarted call) => _toolCall(
  callId: call.callId,
  name: call.toolName,
  arguments: call.arguments,
  fallback: call.summary,
);

/// `tool.complete`.
JsonMap toolCompletePayload(ToolCompleted call) {
  final diff = call.result.data['diff'];
  final image = call.result.media.where((part) => part.isImage).firstOrNull;
  final said = _toolCall(
    callId: call.callId,
    name: call.toolName,
    arguments: call.arguments,
  );
  return {
    ...said,
    'is_error': call.result.isError,
    'result': _boundedResult(call.result),
    'duration_s': call.duration.inMicroseconds / Duration.microsecondsPerSecond,
    'inline_diff': diff is String ? _cut(diff, maxToolText) : null,
    'image_path': image == null ? null : MediaPaths.ofPart(image),
    'summary': ?_news(call.result.summary, said['context']! as String),
  };
}

/// What [summary] tells beyond the words that already stand for the call.
/// Terminal clients show both, one below the other.
String? _news(String? summary, String context) {
  if (summary == null) return null;
  String whole(String text) => text.replaceFirst(RegExp(r'(…|\.\.\.)$'), '');
  final (told, named) = (whole(summary), whole(context));
  final isSaid =
      named.startsWith(told) || named != context && told.startsWith(named);
  return isSaid ? null : summary;
}

JsonMap _toolCall({
  required String callId,
  required String name,
  required JsonMap arguments,
  String fallback = '',
}) {
  final context = callContext(arguments);
  return {
    'tool_id': callId,
    'name': name,
    'context': context.isEmpty ? fallback : context,
    'tool_call_id': callId,
    'tool_name': name,
    'args': _boundedArguments(arguments),
  };
}

/// Keeps what an editor needs, such as the path, when a file's text is large.
JsonMap _boundedArguments(JsonMap arguments) {
  if (canonicalJson(arguments).length <= maxToolText) return arguments;
  final kept = <String, Object?>{};
  var left = maxToolText ~/ 2;
  for (final MapEntry(:key, :value) in arguments.entries.take(64)) {
    if (left <= 0) break;
    final text = value is String ? value : canonicalJson(value);
    final part = _cut(text, left < 4096 ? left : 4096);
    kept[_cut(key, 256)] = part;
    left -= part.length + key.length;
  }
  return kept;
}

String _boundedResult(ToolResult result) => result.text.length <= maxToolText
    ? result.text
    : canonicalJson({
        result.isError ? 'error' : 'output': _cut(
          result.text,
          maxToolText ~/ 2,
        ),
        'truncated': true,
      });

/// Never cuts a character in half.
String _cut(String text, int limit) {
  if (text.length <= limit) return text;
  final end = limit > 0 && (text.codeUnitAt(limit - 1) & 0xfc00) == 0xd800
      ? limit - 1
      : limit;
  return text.substring(0, end);
}

/// `message.complete` of a turn. [usage] is the row of the whole session, and
/// [providers] are those of the phone, whose clock is in [zone].
JsonMap completePayload(
  TurnCompleted turn,
  Phrases say, {
  required JsonMap usage,
  required List<ProviderView> providers,
  required String? zone,
}) {
  final failure = turn.failure;
  final trouble = failure == null
      ? null
      : modelTrouble(failure, say, time: (now: turn.at, zone: zone));
  final text = withFileLines(_finalText(turn, trouble), [
    for (final part in turn.media)
      MediaPaths.reference(MediaPaths.ofPart(part), isImage: part.isImage),
  ]);
  return {
    'text': text,
    'content': text,
    if (turn.reasoning.isNotEmpty) 'reasoning': turn.reasoning,
    // Ours: what else is shown needs the user's word.
    if (turn.pictures.isNotEmpty) 'pictures': turn.pictures,
    // Clients leave the text where they show it already.
    if (turn.repeatsSegment && text.isNotEmpty) ...{
      'response_previewed': true,
      'response_reused': true,
    },
    'admission_id': turn.admissionId,
    'outcome': switch (turn.status) {
      TurnStatus.complete => 'completed',
      TurnStatus.interrupted => 'cancelled',
      TurnStatus.error => 'failed',
    },
    'status': turn.status.name,
    // Nothing was said: clients make no sound and drop the thought they showed.
    // A file that the agent gave is an answer, also without a word.
    if (turn.isSilent && text.isEmpty) 'silent': true,
    'stop_reason': ?switch (turn.limit) {
      TurnLimit.output => 'max_tokens',
      TurnLimit.steps => 'max_turn_requests',
      null => null,
    },
    // Ours: the answer did not come to be as usual.
    'answered': ?turn.notes?.toJson(),
    if (failure != null) ...{
      'error': trouble,
      'error_surface': errorSurface(
        failure,
        providers: providers,
        model: turn.model,
      ),
      'failure_reason': failureCodeOf(failure, provider: turn.model?.provider),
      if (failure.partialText.isNotEmpty) 'partial': true,
    },
    'runtime_footer': ?standInLine(turn.standIn, say),
    'usage': usage,
    'persisted_turn': {
      'row_ids': turn.messageIds,
      'complete': turn.status == TurnStatus.complete,
      'user_row_id': turn.userMessageId,
      'user_row_ids': [?turn.userMessageId],
      'final_assistant_row_id': ?turn.replyMessageId,
      'submission_id': turn.submissionId,
    },
  };
}

/// A failed turn ends with the explanation, after what was already written.
String _finalText(TurnCompleted turn, String? trouble) => [
  if (turn.text.trim() case final text when text.isNotEmpty) text,
  if (turn.status == TurnStatus.error) ?trouble,
].join('\n\n');

/// `message.complete` of a prompt that was taken back before it started.
JsonMap cancelledPayload(String admissionId) => {
  'text': '',
  'content': '',
  'admission_id': admissionId,
  'outcome': 'cancelled',
};

/// Name of the event for a change of a subagent, and its payload.
(String, JsonMap) subagentEvent(SubagentChanged change, {required bool isNew}) {
  final isOver = !const {'queued', 'running'}.contains(change.status);
  return (
    isOver
        ? 'subagent.complete'
        : isNew
        ? 'subagent.start'
        : 'subagent.progress',
    {
      'goal': change.goal,
      'task_count': 1,
      'task_index': 0,
      // Clients ask about a helper by the id of its session.
      'subagent_id': change.childSessionId ?? change.subagentId,
      'child_session_id': ?change.childSessionId,
      'status': change.status,
      if (change.text case final text?) 'summary': _cut(text, maxToolText),
    },
  );
}
