import '../api/event.dart';
import '../api/host.dart';
import '../api/model_trouble.dart';
import '../api/principal.dart';
import '../kernel/kernel.dart';
import '../store/admission_store.dart';
import 'compaction_plan.dart' show cutBefore;

/// The id of the notice about the latest reply in a session. A newer reply
/// replaces it.
String replyNoticeId(String sessionId) => 'reply:$sessionId';

/// Tells the user about the end of a turn they are not watching. Turns of
/// channels answer there, and routines have notices of their own.
void noticeTurnEnd(Kernel kernel, ClaimedPrompt claim, TurnCompleted end) {
  if (kernel.host.status.isForeground) return;
  if (claim.by.surface != Surface.app || end.isSilent) return;
  final kind = switch (end.status) {
    TurnStatus.complete => NoticeKind.reply,
    TurnStatus.error => NoticeKind.failure,
    TurnStatus.interrupted => null,
  };
  if (kind == null) return;
  final text = switch (end.failure) {
    final failure? when kind == NoticeKind.failure => modelTrouble(
      failure,
      kernel.say,
      time: kernel.time,
    ),
    _ => end.text,
  };
  kernel.host.notifier.show(
    HostNotice(
      kind: kind,
      id: replyNoticeId(end.sessionId),
      agentId: end.agentId,
      sessionId: end.sessionId,
      title: kernel.agents.find(end.agentId)?.name ?? '',
      body: noticeText(text),
    ),
  );
}

/// The start of [text] on one line.
String noticeText(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length <= 240 ? line : '${cutBefore(line, 239)}…';
}
