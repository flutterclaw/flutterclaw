import 'package:fc_llm/fc_llm.dart';

import '../attachments/file_notes.dart';
import '../store/message_store.dart';
import '../store/state_store.dart';
import 'refused_turns.dart';
import 'texts.dart';

/// Turns stored rows into the messages of a request.
///
/// The result only depends on the rows and on what [model] can read, and rows
/// that are added later only add messages at the end. That is what keeps the
/// prompt caches of providers valid from one request to the next.
///
/// Whatever the rows look like, the result is well formed: every tool call is
/// followed by its result, in the order of the calls, no message is empty, and
/// the first one is the user's.
///
/// [files] replaces those of the messages with these ids for this request only.
List<LlmMessage> buildMessages(
  List<HistoryRow> history,
  ModelInfo model, {
  Map<int, List<MediaPart>> files = const {},
}) {
  List<MediaPart> filesOf(HistoryRow? row) => row == null || !row.sendsMedia
      ? const []
      : files[row.message.id] ?? row.message.media;
  final rows = withoutLeftOut(history);
  final results = _ToolResults(rows);
  final messages = <LlmMessage>[];
  for (final (index, row) in rows.indexed) {
    final message = row.message;
    if (DisplayKind.notForModel.contains(message.displayKind)) continue;
    switch (message.role) {
      case 'user':
        final parts = _userParts(row, filesOf(row), model);
        if (parts.isNotEmpty) messages.add(LlmMessage(LlmRole.user, parts));
      case 'assistant':
        final text = row.modelText;
        final calls = message.toolCalls;
        final hasText = text.trim().isNotEmpty;
        if (!hasText && calls.isEmpty) continue;
        final pieces = row.replay?.piecesOf(text, calls);
        messages.add(
          LlmMessage(
            LlmRole.assistant,
            pieces ?? [if (hasText) TextPart(text), ...calls],
            replay: pieces == null ? null : row.replay!.state,
          ),
        );
        for (final call in calls) {
          final result = results.take(call.id, index);
          messages.add(_resultOf(call, result, filesOf(result), model));
        }
      default:
      // Results were placed next to their calls. System rows are for people.
    }
  }
  if (messages.isNotEmpty && messages.first.role != LlmRole.user) {
    messages.insert(
      0,
      LlmMessage.user('[The assistant opened this conversation.]'),
    );
  }
  return messages;
}

/// Where the latest answer of the model is in [rows], or -1. What comes after
/// it is new to the model.
int lastAnswerIn(List<HistoryRow> rows) => rows.lastIndexWhere(
  (row) =>
      row.message.role == 'assistant' &&
      !DisplayKind.notForModel.contains(row.message.displayKind),
);

/// Finds the result of a call among the rows after it. Ids can repeat in
/// imported conversations, so each result is used once.
final class _ToolResults {
  _ToolResults(this._rows) {
    for (final (index, row) in _rows.indexed) {
      if (row.message.role != 'tool') continue;
      if (row.message.toolCallId case final id?) {
        (_byId[id] ??= []).add(index);
      }
    }
  }

  final List<HistoryRow> _rows;
  final Map<String, List<int>> _byId = {};

  HistoryRow? take(String callId, int after) {
    final indexes = _byId[callId];
    if (indexes == null) return null;
    final at = indexes.indexWhere((index) => index > after);
    return at < 0 ? null : _rows[indexes.removeAt(at)];
  }
}

LlmMessage _resultOf(
  ToolCallPart call,
  HistoryRow? row,
  List<MediaPart> media,
  ModelInfo model,
) {
  final text = row?.modelText ?? ToolNote.lost(call.name);
  return LlmMessage(LlmRole.tool, [
    ToolResultPart(
      callId: call.id,
      toolName: call.name,
      isError: row?.message.isError ?? true,
      parts: [
        TextPart(
          [
            if (text.trim().isEmpty) '(no output)' else text,
            for (final part in media)
              if (!isSentTo(model, part)) standaloneNote(part),
          ].join('\n\n'),
        ),
        for (final part in media)
          if (isSentTo(model, part)) part.forModel,
      ],
    ),
  ]);
}

List<ContentPart> _userParts(
  HistoryRow row,
  List<MediaPart> media,
  ModelInfo model,
) {
  final seen = [
    for (final part in media)
      if (isSentTo(model, part)) part,
  ];
  final text = _userText(row, row.sendsMedia ? media : row.message.media, seen);
  return [
    for (final part in seen) part.forModel,
    if (text.isNotEmpty) TextPart(text),
  ];
}

String _userText(HistoryRow row, List<MediaPart> media, List<MediaPart> seen) {
  final isDescribed = describesFiles(row.modelText);
  return [
    if (row.modelText.trim().isNotEmpty) row.modelText,
    for (final part in media)
      if (!seen.contains(part))
        if (!isDescribed)
          standaloneNote(part)
        else if (isSentAsMedia(part) && part.transcript == null)
          unseenNote(part),
  ].join('\n\n');
}

/// What the model reads for a message of the user, with a line about each file
/// in place of its content.
String describeUserRow(HistoryRow row) =>
    _userText(row, row.message.media, const []);

/// Whether [model] gets [part] itself, and not only words about it.
bool isSentTo(ModelInfo model, MediaPart part) =>
    _isSent(part) && part.transcript == null && model.reads(part.forModel);

bool _isSent(MediaPart part) => isSentAsMedia(part) && part.refusal == null;

/// Replaces the pictures and files the model would get by a line about them.
/// Returns whether there were any.
bool omitAllMedia(StateStore store, String sessionId) {
  final rows = [
    for (final row in store.messages.history(sessionId))
      if (row.sendsMedia && row.message.media.any(_isSent)) row.message.id,
  ];
  store.transaction(() => rows.forEach(store.messages.omitMedia));
  return rows.isNotEmpty;
}

/// Replaces pictures by a line about them, for a model that does not take them
/// or not so many: first all but the newest, then that one too. Returns whether
/// there were any, so it ends by itself when it is asked again and again.
bool omitRefusedPictures(StateStore store, String sessionId) {
  final rows = [
    for (final row in store.messages.history(sessionId))
      if (row.sendsMedia &&
          row.message.media.any((part) => part.isImage && isSentAsMedia(part)))
        row.message.id,
  ];
  if (rows.isEmpty) return false;
  final refused = rows.length == 1 ? rows : rows.take(rows.length - 1);
  store.transaction(() => refused.forEach(store.messages.omitMedia));
  return true;
}

/// How many pictures of the screen may be in a conversation, and how many of
/// them stay when there are more.
const int _mostScreens = 6;
const int _keptScreens = 2;

/// Replaces the pictures that [toolName] made of the screen, except the latest,
/// because they show what is long gone. Returns whether there were enough.
///
/// Several at once: each time, the provider has to read again what comes after
/// the first of them, and its cache serves until then.
bool omitOldScreens(StateStore store, String sessionId, String toolName) {
  final rows = [
    for (final HistoryRow(:message, :sendsMedia) in store.messages.history(
      sessionId,
    ))
      if (sendsMedia &&
          message.toolName == toolName &&
          message.media.any(isSentAsMedia))
        message.id,
  ];
  if (rows.length <= _mostScreens) return false;
  store.transaction(
    () =>
        rows.take(rows.length - _keptScreens).forEach(store.messages.omitMedia),
  );
  return true;
}

/// Forgets the provider's own data about earlier answers, for a provider that
/// does not accept it any more. Returns whether there was any.
bool forgetReplayOf(StateStore store, String sessionId) {
  final rows = [
    for (final row in store.messages.history(sessionId))
      if (row.replay != null) row.message.id,
  ];
  store.transaction(() => rows.forEach(store.messages.forgetReplay));
  return rows.isNotEmpty;
}
