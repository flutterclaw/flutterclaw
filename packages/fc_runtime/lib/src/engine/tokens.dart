import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';

import '../attachments/file_notes.dart';
import '../store/message_store.dart';
import 'texts.dart';

/// A guess at how many tokens [text] is, on the high side.
///
/// Four Latin characters make about one token; other scripts need far more of
/// them. It only fills the gap until the provider reports the real number.
int estimateTokens(String text) {
  var wide = 0;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) > 0x24f) wide++;
  }
  return ((text.length - wide) / 4 + wide / 1.5).ceil();
}

/// What a provider charges for a picture or a document of ordinary size. The
/// number of bytes says nothing about it. The text of other files is part of the
/// message.
int _mediaTokens(MediaPart part) => part.refusal != null
    ? 0
    : part.isPdf
    ? 6000
    : isSentAsMedia(part)
    ? 1500
    : 0;

/// Tokens a stored message adds to a request.
int estimateRow(HistoryRow row) {
  final message = row.message;
  if (DisplayKind.notForModel.contains(message.displayKind)) return 0;
  var total = 4 + estimateTokens(row.modelText);
  if (row.sendsMedia) {
    for (final part in message.media) {
      total += _mediaTokens(part);
    }
  }
  for (final call in message.toolCalls) {
    total += 8 + estimateTokens(call.name) + estimateTokens(call.argumentsJson);
  }
  // They go back with every request and can be longer than the answer.
  if (row.replay case final replay?) {
    total += estimateTokens(thoughtsIn(replay.state));
  }
  return total;
}

int estimateRows(Iterable<HistoryRow> rows) =>
    rows.fold(0, (total, row) => total + estimateRow(row));

/// Tokens of what comes before the messages.
int estimateFrame(SystemPrompt system, List<ToolSpec> tools) =>
    estimateTokens(system.stable) +
    estimateTokens(system.context) +
    [
      for (final tool in tools)
        estimateTokens(tool.name) +
            estimateTokens(tool.description) +
            estimateTokens(jsonEncode(tool.parameters)),
    ].fold(0, (total, tokens) => total + tokens);
