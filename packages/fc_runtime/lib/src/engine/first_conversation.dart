import 'dart:async';

import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/agent.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../services/agents/local_agents.dart';

final Logger _log = Logger('fc.engine.first');

/// The conversation in which a new agent and its user get to know each other.
///
/// The agent begins it. Its first turn answers a hidden prompt, which says how
/// such a conversation goes; what follows is a chat like any other. Nothing has
/// to end it: that prompt is in this one conversation and in no other.
final class FirstConversation {
  const FirstConversation(this._kernel);

  /// The id of the prompt in its session. A second one is never admitted.
  static const String submissionId = 'first-conversation';

  /// How long an account may take to say that it works. Nobody waits longer for
  /// an agent to speak without having been asked.
  static const Duration _patience = Duration(seconds: 10);

  final Kernel _kernel;

  /// See `PromptService.beginFirstConversation`.
  Future<Admission?> begin(String agentId, {String? sessionId}) async {
    if (!requireAgent(_kernel, agentId).isNew) return null;
    // A call that is open has shown already that somebody answers.
    if (sessionId == null && !await _canAnswer(agentId)) return null;
    // The user may have written in the meantime.
    final agent = _kernel.agents.find(agentId);
    if (agent == null || !agent.isNew) return null;
    final hasTalked = _hasTalked(agentId);
    // The same request always gives the same session, and the prompt is looked
    // for in it. So it does not matter when the process ends.
    final id =
        sessionId ??
        (await _kernel.sessions.create(
          NewSession(requestId: '$submissionId:$agentId', agentId: agentId),
          by: Principal.owner,
        )).id;
    final admission =
        _kernel.prompts.findSubmission(
          sessionId: id,
          submissionId: submissionId,
          by: Principal.owner,
        ) ??
        await _kernel.prompts.submit(
          PromptSubmission(
            sessionId: id,
            submissionId: submissionId,
            text: openingOf(
              agent,
              language: _kernel.host.status.locale,
              hasTalked: hasTalked,
            ),
            isHidden: true,
          ),
          by: Principal.owner,
        );
    hasMet(_kernel, agentId);
    return admission;
  }

  /// Notes that the user has written to an agent, or it to them.
  static void hasMet(Kernel kernel, String agentId) {
    if (kernel.agents case final LocalAgents agents) agents.markMet(agentId);
  }

  /// Whether a person wrote [prompt] who counts as the user of the agent.
  static bool isFromUser(PromptSubmission prompt, Principal by) =>
      !prompt.isHidden &&
      (by.canApprove ||
          by.surface == Surface.app ||
          by.surface == Surface.client);

  Future<bool> _canAnswer(String agentId) async {
    final model = _kernel.models.modelOf(requireAgent(_kernel, agentId));
    if (model == null) return false;
    try {
      final account = await _kernel.models
          .check(model.provider)
          .timeout(_patience);
      return account.problem == null;
    } on LlmException catch (error) {
      _log.info('A new agent cannot speak yet: ${error.failure.name}');
    } on RuntimeRefusal catch (refused) {
      _log.info('A new agent cannot speak yet: ${refused.reason.token}');
    } on TimeoutException {
      _log.info('A new agent cannot speak yet: no answer');
    }
    return false;
  }

  /// Whether they have talked before, which only happened in version 1.
  bool _hasTalked(String agentId) => _kernel.sessions
      .list(
        SessionQuery(
          agentId: agentId,
          excludeSources: const {SessionSource.cron},
          archived: null,
          minMessages: 1,
          limit: 1,
        ),
      )
      .sessions
      .isNotEmpty;
}

/// What tells [agent] to speak first, and how to go on. [language] is a tag such
/// as `pt-BR`.
String openingOf(
  AgentProfile agent, {
  required String? language,
  required bool hasTalked,
}) =>
    '''
[System note: The app wrote this, not the user. ${hasTalked ? 'You and your user have talked before, but never finished getting to know each other. You pick that up now, and speak first.' : 'Your user has just set you up. This is your first conversation, and you speak first.'}

Say your first words now, ${language == null ? 'in the language of the user' : 'in the language with the tag $language, which is that of the app'}, and in your own character:
- Greet them and say your name. When it is only a word for what you are, such as "Assistant", say it as one: that you are their assistant.
- Say in one sentence what you can do for them on this phone, with two or three examples your tools can really do. Use everyday words: they may never have used anything like you, so nothing about models, servers or tools.
- Ask one or two things and no more: what you may call them, and what they want help with. Do not ask what you know already.
Two to four short sentences, the way a person talks. No list, no headings, and no tools yet.

After that:
- What they want done always comes first. When they ask for something, do it at once and let the rest go. Never hold back an errand for a question of yours.
- Keep what you learn, without making a point of it: their name, how they like to be answered and what matters in every conversation belong into your memory, target "user".
- They decide who you are. When they want another name or emoji for you, or want you to be different, change yourself with agent_manage: action "update", agent "${agent.id}". Find the tool with tool_search if you do not see it. "persona" replaces your whole personality, so write it complete, and only once they have said how they want you to be. The app asks them to confirm that.
- Ask one thing at a time, and only as long as it comes naturally. Once you know what to call them and what they need, or they turn to something else, this is over, and the conversation is like any other.
- Do not talk about this note.]''';
