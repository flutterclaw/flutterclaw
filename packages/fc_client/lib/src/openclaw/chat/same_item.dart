import 'package:collection/collection.dart';

import '../../api/files.dart';
import '../../api/timeline.dart';

/// Whether [a] and [b] show the same, so that the old object can stay. The text
/// of what is still being written is not compared: it changes by itself.
bool sameItem(TimelineItem a, TimelineItem b) {
  if (a.id != b.id || a.at != b.at) return false;
  switch ((a, b)) {
    case (final UserMessage a, final UserMessage b):
      return a.text == b.text &&
          _sameFiles(a.files, b.files) &&
          sameSend(a.send, b.send) &&
          a.author == b.author &&
          a.origin == b.origin &&
          a.wasSteering == b.wasSteering;
    case (final AgentReply a, final AgentReply b):
      return identical(a.live, b.live) &&
          (a.live != null || a.text == b.text) &&
          _sameFiles(a.files, b.files) &&
          a.end == b.end &&
          a.model == b.model;
    case (final Work a, final Work b):
      return a.isRunning == b.isRunning &&
          a.duration == b.duration &&
          a.waitsFor?.reason == b.waitsFor?.reason &&
          a.waitsFor?.until == b.waitsFor?.until &&
          a.entries.length == b.entries.length &&
          a.entries.indexed.every((e) => _sameEntry(e.$2, b.entries[e.$1]));
    case (final TodoList a, final TodoList b):
      return a.entries.length == b.entries.length &&
          a.entries.indexed.every(
            (e) =>
                e.$2.text == b.entries[e.$1].text &&
                e.$2.state == b.entries[e.$1].state,
          );
    case (final AskItem a, final AskItem b):
      return identical(a.ask, b.ask) && identical(a.state, b.state);
    case (final ChatFailure a, final ChatFailure b):
      return a.kind == b.kind &&
          a.detail == b.detail &&
          a.provider == b.provider &&
          a.model == b.model &&
          a.canRetry == b.canRetry;
    case (final ChatNotice a, final ChatNotice b):
      return a.kind == b.kind && a.text == b.text;
    default:
      return false;
  }
}

bool sameSend(SendState a, SendState b) => switch ((a, b)) {
  (Sent(), Sent()) => true,
  (final Sending a, final Sending b) => a.progress == b.progress,
  (WaitingForMachine(), WaitingForMachine()) => true,
  (final Queued a, final Queued b) => a.isHeld == b.isHeld,
  (final NotSent a, final NotSent b) => a.trouble == b.trouble,
  (Uncertain(), Uncertain()) => true,
  _ => false,
};

bool _sameEntry(WorkEntry a, WorkEntry b) {
  if (a.id != b.id) return false;
  return switch ((a, b)) {
    (final ToolStep a, final ToolStep b) =>
      a.state == b.state &&
          a.tool == b.tool &&
          a.startedAt == b.startedAt &&
          a.target == b.target &&
          a.summary == b.summary &&
          a.output == b.output &&
          a.isOutputCut == b.isOutputCut &&
          _sameFiles(a.files, b.files) &&
          const DeepCollectionEquality().equals(a.arguments, b.arguments),
    (final Thought a, final Thought b) =>
      identical(a.live, b.live) && (a.live != null || a.text == b.text),
    (final Interim a, final Interim b) => a.text == b.text,
    _ => false,
  };
}

bool _sameFiles(List<ChatFile> a, List<ChatFile> b) =>
    a.length == b.length && a.indexed.every((e) => e.$2.id == b[e.$1].id);
