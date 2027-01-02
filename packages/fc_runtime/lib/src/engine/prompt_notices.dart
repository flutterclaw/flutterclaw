import 'package:logging/logging.dart';

import '../api/host.dart';
import '../api/interaction.dart';
import '../api/principal.dart';
import '../kernel/kernel.dart';
import 'notices.dart';
import 'waiting_prompt.dart';

final Logger _log = Logger('fc.engine.interactions');

/// The notifications about what waits for an answer.
final class PromptNotices {
  const PromptNotices(this._kernel);

  final Kernel _kernel;

  /// Shows a notification, unless the user is looking at the app and asked there
  /// themselves.
  void show(WaitingPrompt waiting) {
    final isWatched =
        _kernel.host.status.isForeground &&
        (waiting.asker.surface == Surface.app ||
            waiting.asker.surface == Surface.client);
    if (isWatched || waiting.hasNotice || waiting.isOver) return;
    final prompt = waiting.prompt;
    final notice = HostNotice(
      kind: switch (prompt) {
        ApprovalPrompt() => NoticeKind.approval,
        ClarifyPrompt() => NoticeKind.question,
      },
      id: _idOf(prompt),
      agentId: prompt.agentId,
      sessionId: prompt.sessionId.isEmpty ? null : prompt.sessionId,
      promptId: prompt.id,
      title: _kernel.agents.find(prompt.agentId)?.name ?? '',
      body: noticeText(switch (prompt) {
        ApprovalPrompt(:final action) => action,
        ClarifyPrompt(:final questions) => questions.first.text,
      }),
    );
    try {
      _kernel.host.notifier.show(notice);
      waiting.hasNotice = true;
    } on Object catch (error, trace) {
      // The question stands without it: every client shows it, and a tool that
      // failed for this would leave a card behind that nobody waits for.
      _log.warning('The notice of a question was not shown', error, trace);
    }
  }

  void dismiss(WaitingPrompt waiting) {
    if (waiting.hasNotice) {
      _kernel.host.notifier.dismiss(_idOf(waiting.prompt));
    }
  }

  static String _idOf(OpenPrompt prompt) => 'prompt:${prompt.id}';
}
