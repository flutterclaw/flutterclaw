import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ToolSpec;

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/memory/memory_editor.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';

/// `memory`: keeps the notes that are part of every conversation.
final class MemoryTool extends Tool
    implements OwnerOnly, WritesStandingText, TakesShortCalls {
  MemoryTool(this._kernel);

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'memory',
    description:
        'Keep lasting facts that every future conversation will see. Memory is '
        'small, so keep entries short.\n'
        'Put all changes to one target into one call; they are made together, '
        'and the size limit counts for the result only, so one call can remove '
        'old entries and add new ones.\n'
        "Targets: 'user' is who the user is (name, preferences, style); "
        "'memory' is your notes (environment, conventions, lessons).\n"
        'Save unasked when the user states a lasting fact about themselves or '
        'people around them, a standing wish or a correction, never a one-off '
        'request.\n'
        'Save only what matters in every session. How to do a kind of task '
        'belongs in a skill. Do not save task progress, raw data, passwords or '
        'what is easy to find again; session_search finds old conversations.',
    parameters: schema(
      {
        'target': oneOf(const ['memory', 'user'], 'What to change.'),
        'operations': list(
          object(
            {
              'action': oneOf(
                const ['add', 'patch', 'remove'],
                'patch replaces old_text inside an entry, remove deletes the '
                'whole entry that contains it.',
              ),
              'content': text(
                'The new entry, or the text that replaces '
                'old_text.',
              ),
              'old_text': text(
                'For patch and remove: exact text from one '
                'entry.',
              ),
            },
            required: ['action'],
          ),
          'The changes, in order.',
        ),
      },
      required: ['target', 'operations'],
    ),
    shortSpec: _shortSpec,
    toolset: 'memory',
    risk: ToolRisk.write,
    isEager: true,
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.scheduled,
    },
  );

  /// One change without a list around it, which fits into the smallest window
  /// next to the calendar and the web.
  static final ToolSpec _shortSpec = ToolSpec(
    name: 'memory',
    description:
        'Save a lasting fact for every future chat, such as when the user asks '
        'you to remember something.',
    parameters: schema(
      {
        'target': oneOf(const ['user', 'memory'], 'user: about the user.'),
        'action': {
          'type': 'string',
          'enum': ['add', 'patch', 'remove'],
        },
        'content': text('The new text.'),
        'old_text': text('For patch and remove: exact old text.'),
      },
      required: ['target', 'action'],
    ),
  );

  @override
  JsonMap wholeCall(JsonMap arguments) {
    const parts = {'action', 'content', 'old_text'};
    if (arguments['operations'] != null ||
        !arguments.keys.any(parts.contains)) {
      return arguments;
    }
    return {
      for (final MapEntry(:key, :value) in arguments.entries)
        if (!parts.contains(key)) key: value,
      'operations': [
        {
          for (final MapEntry(:key, :value) in arguments.entries)
            if (parts.contains(key)) key: value,
        },
      ],
    };
  }

  bool _isOn(String target) => _kernel.setting(
    target == 'user' ? 'memory.user_profile_enabled' : 'memory.memory_enabled',
    true,
  );

  @override
  bool isAvailable(Principal principal) => _isOn('memory') || _isOn('user');

  @override
  bool writesStandingText(JsonMap arguments, ToolContext context) => true;

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: [
          for (final item in arguments.objects('operations')) _shown(item, say),
        ].join('\n'),
        explanation: arguments.str('target') == 'user'
            ? say('Changes what the agent knows about you.')
            : say('Changes the memory of the agent.'),
        scope: 'memory',
        scopeLabel: say('changing its memory'),
        facts: ActionFacts(
          operation: commonAction(arguments.objects('operations')),
        ),
      );

  static String _shown(JsonMap operation, Phrases say) {
    final text = switch (operation.text('content')) {
      final content? => movedIn(content, say: say),
      null => '',
    };
    final old = switch (operation.text('old_text')) {
      final old? => movedIn(old, say: say),
      null => '',
    };
    return switch (operation.str('action')) {
      'add' => say('Add: {text}', {'text': text}),
      'remove' => say('Remove: {text}', {'text': old.isEmpty ? text : old}),
      _ => [
        say('Old text: {text}', {'text': old}),
        say('New text: {text}', {'text': text}),
      ].join('\n'),
    };
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final target = arguments.requireStr('target');
    if (!_isOn(target)) {
      throw ToolFailure('The user turned the $target store off.');
    }
    final operations = [
      for (final item in arguments.objects('operations'))
        switch (item.str('action')) {
          'add' => MemoryOperation.add(item.str('content') ?? ''),
          'patch' || 'replace' => MemoryOperation.patch(
            oldText: item.str('old_text') ?? '',
            content: item.str('content') ?? '',
          ),
          'remove' => MemoryOperation.remove(item.str('old_text') ?? ''),
          final other => throw ToolFailure(
            'The action "$other" is not known. Use add, patch or remove.',
          ),
        },
    ];
    final edit = await _kernel.memory.apply(
      context.agentId,
      target == 'user' ? AgentDocument.user : AgentDocument.memory,
      operations,
    );
    final json = edit.toJson(target: target);
    return ToolResult(
      text: canonicalJson(json),
      isError: !edit.isSaved,
      summary: edit.isSaved ? context.say('Memory updated') : null,
      data: json,
      wasExecuted: edit.isSaved,
    );
  }
}
