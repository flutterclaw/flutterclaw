import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../policy/surface_resolver.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'agent_reference.dart';
import 'session_search.dart';

/// `session_search`: finds and reads earlier conversations. They are nobody
/// else's business, not even of people the owner lets write to the agent.
final class SessionSearchTool extends Tool
    implements HasVariableTrust, HasVariableRisk, HasRiskByPlace, OwnerOnly {
  SessionSearchTool(this._kernel);

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'session_search',
    description:
        'Search or read past conversations. query finds conversations that '
        'mention something, also what a summary has replaced in this one, and '
        'your older notes in the folder memory; after and before without query '
        'list the conversations of that time; query '
        'with session_id searches inside one; '
        'session_id with around_message_id shows the messages around a match; '
        'session_id alone reads the conversation, with after and before what '
        'was said in it at that time; without arguments you get '
        'the most recent ones. status tells the model, the tokens and the cost '
        'of this conversation or of session_id. Only knows what was said, so when the user '
        'names a file, a page or an app, look there first.',
    parameters: schema({
      'query': text(
        'Words or an "exact phrase"; a OR b. What has every word is looked for '
        'first, then what has any. Put spaces between words, also in Chinese, '
        'Japanese and Thai.',
      ),
      'session_id': text('A conversation from an earlier result.'),
      'around_message_id': integer('Message in the middle of what to show.'),
      'window': integer('Messages on each side.', min: 1, max: 20, fallback: 5),
      'limit': integer('Most conversations.', min: 1, max: 10),
      'sort': oneOf(const [
        'newest',
        'oldest',
      ], 'Order of the matches; the best ones first if left out.'),
      'after': text(
        'Said on or after: a date or a time where the user is, or an age such '
        'as 7d.',
      ),
      'before': text(
        'Said before, in the same form. For a whole day this is the next one.',
      ),
      'exclude_session_ids': list(text(), 'Conversations to leave out.'),
      'role_filter': text(
        'Roles to include, by default "user,assistant". Add "tool" for the '
        'output of tools.',
      ),
      'status': flag('Model, tokens and cost instead of what was said.'),
      'agent': text(
        'Another agent of this phone whose conversations to look at. Only when '
        'the user asks for it in the app; they are asked to allow it.',
      ),
    }),
    toolset: 'memory',
    isParallelSafe: true,
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.scheduled,
      Surface.subagent,
    },
  );

  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      SessionSearch.rolesIn(arguments).contains('tool') ||
      result.data.flag(SessionSearch.hasOthers);

  @override
  ToolRisk get lowestRisk => ToolRisk.read;

  /// The conversations of an agent are its own. Another one gets to see them
  /// when the user agrees.
  @override
  ToolRisk riskOf(JsonMap arguments) =>
      arguments.text('agent') == null ? ToolRisk.read : ToolRisk.readPrivate;

  @override
  ToolRisk riskHere(JsonMap arguments, ToolContext context) =>
      _otherAgent(arguments, context) == null || !_isInApp(context)
      // Where it is refused, nobody is asked first.
      ? ToolRisk.read
      : ToolRisk.readPrivate;

  bool _isInApp(ToolContext context) =>
      originOf(_kernel, context.principal, context.sessionId).surface ==
      Surface.app;

  AgentProfile? _otherAgent(JsonMap arguments, ToolContext context) =>
      switch (arguments.text('agent')) {
        final name? => switch (agentNamed(_kernel, name)) {
          final agent? when agent.id != context.agentId => agent,
          _ => null,
        },
        null => null,
      };

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final what =
        arguments.text('query') ??
        arguments.text('session_id') ??
        (_asksForStatus(arguments)
            ? say('Model, tokens and cost')
            : say('Recent chats'));
    final name = arguments.text('agent');
    if (name == null) {
      return ToolActionSummary(
        action: what,
        explanation: say('Searches earlier chats.'),
      );
    }
    final agent = agentNamed(_kernel, name);
    final shown = oneLine(agent?.name ?? name, 80);
    return ToolActionSummary(
      action: [
        say('Agent: {name}', {'name': shown}),
        what,
      ].join('\n'),
      explanation: say('Reads the chats of another agent.'),
      scope: agent == null ? null : 'chats ${agent.id}',
      scopeLabel: say('reading the chats of {name}', {'name': shown}),
    );
  }

  static bool _asksForStatus(JsonMap arguments) => arguments['status'] == true;

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async =>
      SessionSearch(
        _kernel,
        arguments,
        context,
        agentId: _agentIn(arguments, context),
      ).run();

  /// Whose conversations to look at.
  String _agentIn(JsonMap arguments, ToolContext context) {
    final name = arguments.text('agent');
    if (name == null) return context.agentId;
    final agent = requireAgentNamed(_kernel, name);
    if (agent.id != context.agentId && !_isInApp(context)) {
      throw const ToolFailure(
        'The conversations of another agent can only be read when the owner '
        'asks for it in the app.',
      );
    }
    return agent.id;
  }
}
