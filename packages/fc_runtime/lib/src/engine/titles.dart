import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import 'accounting.dart';
import 'compaction_plan.dart' show cutBefore;
import 'lease_keeper.dart';
import 'parts.dart';
import 'side_call.dart';
import 'silence.dart';

final Logger _log = Logger('fc.engine.titles');

/// Names conversations after their first exchange.
final class Titles {
  Titles(this._kernel);

  final Kernel _kernel;
  final CancelToken _cancel = CancelToken();
  final Set<String> _busy = {};

  /// Names the session after what the user asked first, for a turn that ended
  /// without an answer. A model is not asked: it may be what failed.
  void nameByOpening(String sessionId) {
    try {
      if (!_wants(_kernel.store.sessions.find(sessionId))) return;
      final opening = _openingOf(sessionId);
      if (opening == null) return;
      final title = _firstWords(opening);
      if (title.isNotEmpty) _save(sessionId, title);
    } on Object catch (error, stack) {
      _log.warning('A title could not be made', error, stack);
    }
  }

  /// Whether something is left that a name could be made of.
  bool hasOpening(String sessionId) => _openingOf(sessionId) != null;

  static bool _wants(SessionRecord? session) =>
      session != null &&
      session.title == null &&
      !session.isHidden &&
      session.contactName == null &&
      session.source != SessionSource.cron &&
      session.source != SessionSource.subagent;

  /// Gives the session a title if it needs one. [models] answered its last turn.
  /// Never throws; without a usable answer the first words of the user serve.
  Future<void> name(String sessionId, List<ModelRef> models) async {
    if (_cancel.isCancelled || !_busy.add(sessionId)) return;
    try {
      if (!_wants(_kernel.store.sessions.find(sessionId))) return;
      final opening = _openingOf(sessionId);
      if (opening == null) return;
      final title =
          await _ask(sessionId, opening, models) ?? _firstWords(opening);
      if (title.isNotEmpty) _save(sessionId, title);
    } on CancelledException {
      // The runtime closes. The next exchange tries again.
    } on Object catch (error, stack) {
      _log.warning('A title could not be made', error, stack);
    } finally {
      _busy.remove(sessionId);
    }
  }

  /// The first thing the user said that has words in it.
  String? _openingOf(String sessionId) {
    final page = _kernel.store.messages.page(
      sessionId,
      const MessageQuery(limit: 20, newestFirstPage: false),
    );
    String? fileName;
    for (final message in page.messages) {
      if (message.role != 'user' || message.displayKind != null) continue;
      final text = (message.displayText ?? message.text).trim();
      if (text.isNotEmpty) return text;
      fileName ??= message.media.firstOrNull?.name;
    }
    return fileName;
  }

  Future<String?> _ask(
    String sessionId,
    String opening,
    List<ModelRef> models,
  ) async {
    final candidates = sideModels(_kernel, models);
    if (candidates.isEmpty) return null;
    final lease = LeaseKeeper(_kernel);
    final timings = _kernel.turns.timings;
    final cancel = _cancel.child();
    try {
      await lease.take(cancel);
      final token = lease.guard(cancel);
      final LlmCompleted answer;
      try {
        answer = await sideCall(
          _kernel,
          (token) => LlmRequest(
            models: candidates,
            system: const SystemPrompt.plain(_instructions),
            messages: [
              LlmMessage.user(redactSecrets(cutBefore(opening, 2000))),
            ],
            cancel: token,
            maxOutputTokens: 512,
            effort: ReasoningEffort.none,
            pacing: CachePacing.oneShot,
            purpose: LlmPurpose.title,
          ),
          cancel: token,
          total: timings.titleTotal,
        );
      } on CancelledException {
        _cancel.throwIfCancelled();
        return null; // The system put us to sleep. A title is not worth waiting.
      } finally {
        lease.unguard(token);
      }
      if (_kernel.store.sessions.find(sessionId) == null) return null;
      _kernel.store.transaction(
        () => bookUsage(
          _kernel,
          sessionId: sessionId,
          model: answer.model,
          usage: answer.usage,
        ),
      );
      return readTitle(answer.message.text);
    } on LlmException catch (error) {
      _log.info('No title from the model: ${error.failure.name}');
      return null;
    } finally {
      cancel.dispose();
      lease.release();
    }
  }

  void _save(String sessionId, String title) {
    final session = _kernel.store.transaction(() {
      // The user may have named it in the meantime.
      if (!_wants(_kernel.store.sessions.find(sessionId))) return null;
      return _kernel.store.sessions.update(sessionId, {
        'title': title,
        'title_source': 'auto',
      });
    });
    if (session == null) return;
    _kernel.events.emit(
      (cursor) => SessionTitled(
        cursor: cursor,
        at: _kernel.now,
        agentId: session.agentId,
        sessionId: sessionId,
        title: title,
      ),
    );
  }

  /// Gives up what is running.
  void close() => _cancel.cancel('The runtime closes.');
}

const Set<String> _examples = {
  'fix login button on mobile',
  'restaurant ideas for saturday',
  'code changes',
};

/// Reads the title out of an answer, which is JSON when the model follows
/// instructions. Null when it is not a title.
String? readTitle(String answer) {
  final object = RegExp(r'\{[^{}]*\}', dotAll: true).firstMatch(answer)?[0];
  final raw =
      tryDecodeJsonObject(object)?.text('title') ??
      (answer.contains('\n') || answer.contains('{') ? null : answer);
  if (raw == null) return null;
  final title = raw
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceFirst(RegExp(r'^\s*title:\s*', caseSensitive: false), '')
      .replaceAll(RegExp(r'^[\s"“”«»*#]+|[\s"“”«»*.]+$'), '');
  // A long answer is a reply to the message, not a name for it.
  if (title.isEmpty || title.length > 100) return null;
  if (readSilence(title, SilenceRule.chat).isSilent ||
      _examples.contains(title.toLowerCase())) {
    return null;
  }
  return title.length <= 80 ? title : '${cutBefore(title, 79)}…';
}

String _firstWords(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final words = line.split(' ').take(7).join(' ');
  final isCut = words.length < line.length;
  final short = words.length <= 60 ? words : cutBefore(words, 59);
  return isCut || short.length < words.length ? '$short…' : short;
}

const String _instructions =
    "You name chat sessions. Given the user's opening message, write a title "
    'that lets them find this conversation again in a list.\n\n'
    'Rules:\n'
    '- 3 to 7 words, sentence case (capitalize only the first word and proper '
    'nouns).\n'
    '- Name what the user wants DONE, not that they asked a question.\n'
    '- Keep technical terms, filenames, numbers, and error codes exact.\n'
    '- Drop filler words: the, this, my, a, an.\n'
    "- No trailing punctuation, no quotes, no tool names, no 'Title:' prefix.\n"
    '- Never answer the message. Name it.\n'
    '- Always produce something, even for a bare greeting.\n'
    "- Write the title in the same language as the user's message.\n\n"
    'Good: {"title": "Fix login button on mobile"}\n'
    'Good: {"title": "Restaurant ideas for Saturday"}\n'
    'Good: {"title": "Friendly greeting"}\n'
    'Too vague: {"title": "Code changes"}\n\n'
    'Reply with JSON only: {"title": "..."}';
