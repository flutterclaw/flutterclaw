/// Whether two items look the same, so that the older object can stay where the
/// screen already has it.
library;

import 'package:collection/collection.dart';

import '../api/asks.dart';
import '../api/files.dart';
import '../api/timeline.dart';

const DeepCollectionEquality _deep = DeepCollectionEquality();

/// [next], or [before] if nothing about it changed.
TimelineItem keepItem(TimelineItem? before, TimelineItem next) =>
    before != null && isSameItem(before, next) ? before : next;

bool isSameItem(TimelineItem a, TimelineItem b) {
  if (identical(a, b)) return true;
  if (a.id != b.id || a.at != b.at) return false;
  return switch ((a, b)) {
    (final UserMessage a, final UserMessage b) =>
      a.text == b.text &&
          a.author == b.author &&
          a.origin == b.origin &&
          a.wasSteering == b.wasSteering &&
          a.canEdit == b.canEdit &&
          a.rowId == b.rowId &&
          isSameSend(a.send, b.send) &&
          areSameFiles(a.files, b.files),
    (final AgentReply a, final AgentReply b) =>
      a.text == b.text &&
          identical(a.live, b.live) &&
          a.end == b.end &&
          a.model == b.model &&
          a.standsInFor == b.standsInFor &&
          a.effort == b.effort &&
          a.footer == b.footer &&
          a.delivery == b.delivery &&
          const ListEquality<String>().equals(a.pictures, b.pictures) &&
          a.rowId == b.rowId &&
          areSameFiles(a.files, b.files),
    (final Work a, final Work b) =>
      a.isRunning == b.isRunning &&
          a.duration == b.duration &&
          _isSamePause(a.waitsFor, b.waitsFor) &&
          areIdentical(a.entries, b.entries),
    (final TodoList a, final TodoList b) => areSameTodos(a.entries, b.entries),
    (final AskItem a, final AskItem b) =>
      isSameAsk(a.ask, b.ask) && isSameAskState(a.state, b.state),
    (final ChatFailure a, final ChatFailure b) =>
      a.kind == b.kind &&
          a.detail == b.detail &&
          a.provider == b.provider &&
          a.model == b.model &&
          a.retryAt == b.retryAt &&
          a.canContinue == b.canContinue &&
          a.canRetry == b.canRetry,
    (final ChatNotice a, final ChatNotice b) =>
      a.kind == b.kind && a.text == b.text && a.chatId == b.chatId,
    _ => false,
  };
}

/// [next], or [before] if nothing about it changed.
WorkEntry keepEntry(WorkEntry? before, WorkEntry next) =>
    before != null && isSameEntry(before, next) ? before : next;

bool isSameEntry(WorkEntry a, WorkEntry b) {
  if (identical(a, b)) return true;
  if (a.id != b.id) return false;
  return switch ((a, b)) {
    (final ToolStep a, final ToolStep b) =>
      a.tool == b.tool &&
          a.target == b.target &&
          a.label == b.label &&
          a.state == b.state &&
          a.startedAt == b.startedAt &&
          a.duration == b.duration &&
          a.progress == b.progress &&
          a.message == b.message &&
          a.summary == b.summary &&
          a.output == b.output &&
          a.isOutputCut == b.isOutputCut &&
          a.diff == b.diff &&
          a.place == b.place &&
          a.isParallel == b.isParallel &&
          areSameFiles(a.files, b.files) &&
          _deep.equals(a.arguments, b.arguments),
    (final Thought a, final Thought b) =>
      a.text == b.text && identical(a.live, b.live) && a.duration == b.duration,
    (final Interim a, final Interim b) => a.text == b.text,
    (final Helper a, final Helper b) =>
      a.goal == b.goal &&
          a.state == b.state &&
          a.activity == b.activity &&
          a.summary == b.summary &&
          a.stepCount == b.stepCount &&
          a.duration == b.duration &&
          a.chatId == b.chatId,
    _ => false,
  };
}

bool isSameSend(SendState a, SendState b) => switch ((a, b)) {
  (Sent(), Sent()) ||
  (WaitingForMachine(), WaitingForMachine()) ||
  (Uncertain(), Uncertain()) => true,
  (final Sending a, final Sending b) => a.progress == b.progress,
  (final Queued a, final Queued b) => a.isHeld == b.isHeld,
  (final NotSent a, final NotSent b) => a.trouble == b.trouble,
  _ => false,
};

bool isSameAsk(Ask a, Ask b) => switch ((a, b)) {
  (final ApprovalAsk a, final ApprovalAsk b) =>
    a.id == b.id &&
        a.action == b.action &&
        a.explanation == b.explanation &&
        a.diff == b.diff &&
        a.expiresAt == b.expiresAt &&
        _deep.equals(a.choices, b.choices),
  (final QuestionAsk a, final QuestionAsk b) =>
    a.id == b.id &&
        a.expiresAt == b.expiresAt &&
        a.questions.length == b.questions.length &&
        _deep.equals(a.given, b.given) &&
        IterableZip([a.questions, b.questions]).every(
          (pair) =>
              pair[0].id == pair[1].id &&
              pair[0].text == pair[1].text &&
              pair[0].choices.length == pair[1].choices.length,
        ),
  _ => false,
};

bool isSameAskState(AskState a, AskState b) => switch ((a, b)) {
  (AskOpen(), AskOpen()) => true,
  (final AskAnswering a, final AskAnswering b) => a.choice == b.choice,
  (final AskAnswered a, final AskAnswered b) =>
    a.choice == b.choice &&
        a.by == b.by &&
        a.at == b.at &&
        _deep.equals(a.answers, b.answers),
  (final AskOver a, final AskOver b) => a.wasWithdrawn == b.wasWithdrawn,
  _ => false,
};

bool areSameFiles(List<ChatFile> a, List<ChatFile> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id) return false;
  }
  return true;
}

bool areSameTodos(List<TodoEntry> a, List<TodoEntry> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].text != b[i].text || a[i].state != b[i].state) return false;
  }
  return true;
}

bool areIdentical(List<Object> a, List<Object> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

bool _isSamePause(WorkPause? a, WorkPause? b) =>
    a?.reason == b?.reason && a?.until == b?.until;
