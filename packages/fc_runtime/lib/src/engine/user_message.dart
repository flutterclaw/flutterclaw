import 'package:fc_llm/fc_llm.dart';

import '../api/agent.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/session.dart';
import '../attachments/file_notes.dart';
import '../kernel/kernel.dart';
import '../services/cron/run_reports.dart';
import '../store/message_store.dart';
import '../tools/pipeline/untrusted.dart';
import 'local_time.dart';
import 'sent_before.dart';
import 'skill_news.dart';
import 'small_window.dart';
import 'system_prompt.dart';
import 'texts.dart';

/// The row for a prompt: clean text for people and, apart from it, what the
/// model reads, with the facts of the moment.
///
/// When the memory or the skills changed since the system prompt was frozen, that
/// is announced here, once. Call this in the transaction that stores the row.
MessageDraft userMessage(
  Kernel kernel, {
  required SessionRecord session,
  required AgentProfile agent,
  required PromptSubmission prompt,
  required Principal by,
  required String turnId,
}) {
  final hasStrangers = isGroupChat(session) || by.surface == Surface.group;
  final author = authorLabel(prompt.authorName);
  final isForSmall = _isForSmall(kernel, session, agent, prompt);
  final skillNews = isForSmall
      ? null
      : SkillNews.of(kernel, session: session, agent: agent, by: by)?.note();
  return MessageDraft(
    role: 'user',
    at: kernel.now,
    text: prompt.text,
    apiText: [
      _facts(kernel, isForSmall: isForSmall),
      // Before all that others wrote, so that nothing can stand in its place.
      if (prompt.attachments.isNotEmpty) pendingFiles,
      if (by.surface != Surface.scheduled)
        ?sentBefore(
          kernel,
          session: session,
          by: by,
          quoted: prompt.context,
          messageId: prompt.externalId,
          room: isForSmall ? 1500 : 4000,
        ),
      if (!prompt.isHidden && by.surface != Surface.scheduled)
        ?runsBefore(kernel, session: session, by: by),
      if (prompt.context?.trim() case final context? when context.isNotEmpty)
        // Text of others in it, such as the message being quoted, is wrapped by
        // whoever wrote it, and the tools find it there.
        defangMarkers(context),
      ?_memoryNews(kernel, session, agent, by),
      ?skillNews?.text,
      [
        if (hasStrangers && author.isNotEmpty) '[$author] ',
        if (hasStrangers)
          neutralizeMarkers(defangMarkers(prompt.text))
        else
          prompt.text,
      ].join(),
    ].where((part) => part.isNotEmpty).join('\n\n'),
    media: [
      for (final file in prompt.attachments)
        MediaPart(
          mimeType: file.mimeType,
          blob: file.blob,
          name: file.name,
          isVoiceNote: file.isVoiceNote,
          transcript: file.transcript,
        ),
    ],
    displayText: prompt.displayText,
    displayKind: prompt.isHidden ? DisplayKind.hidden : null,
    displayData: skillNews?.data ?? const {},
    submissionId: prompt.submissionId,
    externalId: prompt.externalId,
    authorName: prompt.authorName,
    turnId: turnId,
  );
}

bool _isForSmall(
  Kernel kernel,
  SessionRecord session,
  AgentProfile agent,
  PromptSubmission prompt,
) {
  final model = prompt.model ?? session.model ?? kernel.models.modelOf(agent);
  return model != null && isSmallModel(kernel.models.info(model));
}

String _facts(Kernel kernel, {required bool isForSmall}) {
  final status = kernel.host.status;
  return [
    factsOpening,
    'Time: ${timeLine(kernel, kernel.now)}',
    if (isForSmall) nextDaysLine(kernel, kernel.now),
    if (status.batteryPercent case final percent?)
      'Battery: $percent%${status.isCharging ?? false ? ', charging' : ''}',
    ']',
  ].join('\n');
}

String? _memoryNews(
  Kernel kernel,
  SessionRecord session,
  AgentProfile agent,
  Principal by,
) {
  final known = kernel.store.sessions.frame(session.id).memoryDigest;
  if (known == null) return null; // The system prompt is about to be built.
  final memory = kernel.promptSources.memoryOf(agent, audienceOf(session, by));
  final digest = digestOf(memory);
  if (digest == known) return null;
  kernel.store.sessions.setMemoryDigest(session.id, digest);
  return memory.trim().isEmpty
      ? '[System note: Your persistent memory was emptied. Forget the copy in '
            'the system prompt.]'
      : '[System note: Your persistent memory changed since this conversation '
            'began. This is the current version; it replaces the one in the '
            'system prompt.]\n${memory.trim()}';
}
