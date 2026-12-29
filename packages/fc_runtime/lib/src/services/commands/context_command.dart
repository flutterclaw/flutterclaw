import 'dart:math';

import '../../engine/compaction_plan.dart';
import '../../engine/tokens.dart';
import 'model_commands.dart';
import 'slash_command.dart';

/// How full the chat is, what fills it, and when the next summary comes.
String contextParts(CommandCall call) {
  final say = call.say;
  final model = modelOf(call);
  final window = model == null
      ? null
      : call.kernel.models.info(model).contextWindow;
  final summaryAt = window == null
      ? null
      : summaryPoint(call.kernel.config, window);
  final parts = _partsOf(call);
  final guessed = parts.values.fold(0, (total, tokens) => total + tokens);
  final used = call.session.contextTokens;
  // The provider has counted the whole. Our guess only says how it is shared.
  final scale = used > 0 && guessed > 0 ? used / guessed : 1.0;
  return [
    contextLine(call),
    if (guessed > 0) ...[
      '',
      for (final MapEntry(key: part, value: tokens) in parts.entries)
        '- ${say('{part}: about {count}', {'part': switch (part) {
          _Part.instructions => say('Instructions'),
          _Part.tools => say('Tools'),
          _Part.conversation => say('Conversation'),
          _Part.results => say('Results of tools'),
        }, 'count': (tokens * scale).round()})}',
    ],
    if (window != null) ...[
      '',
      summaryAt == null
          ? say('Long chats are not summarized. You can turn it on.')
          : say(
              'Older messages are summarized at about {count} ({percent}%). '
              '/compress does it now.',
              {
                'count': summaryAt,
                'percent': (summaryAt * 100 / window).round(),
              },
            ),
    ],
  ].join('\n');
}

enum _Part { instructions, tools, conversation, results }

Map<_Part, int> _partsOf(CommandCall call) {
  final store = call.kernel.store;
  final frame = store.sessions.frame(call.session.id);
  final system = frame.system;
  final instructions = system == null ? 0 : estimateFrame(system, const []);
  final tools = system == null
      ? 0
      : estimateFrame(system, [
              for (final tool in call.kernel.toolBox.described(
                frame.toolNames ?? const [],
              ))
                tool.spec,
            ]) -
            instructions;
  var conversation = 0;
  var results = 0;
  for (final row in store.messages.history(call.session.id)) {
    final tokens = estimateRow(row);
    if (row.message.role == 'tool') {
      results += tokens;
    } else {
      conversation += tokens;
    }
  }
  return {
    _Part.instructions: instructions,
    _Part.tools: max(0, tools),
    _Part.conversation: conversation,
    _Part.results: results,
  };
}
