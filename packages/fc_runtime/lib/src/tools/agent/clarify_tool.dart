import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/interaction.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../schema.dart';
import '../tool_failure.dart';

/// `clarify`: questions to the user.
final class ClarifyTool extends Tool {
  ClarifyTool(this._kernel);

  static const String toolName = 'clarify';

  /// Outcomes without an answer.
  static const String timedOut = 'timed_out';
  static const String cancelled = 'cancelled';

  static const int _maxQuestions = 5;
  static const int _maxChoices = 4;

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: toolName,
    description:
        'Ask the user when you need a decision. Put independent questions into '
        'one call. Give choices where you can, the one you recommend first, '
        'and never repeat them in the text of the question; the user can '
        'always write something else. Do not ask what you can find out '
        'yourself.',
    parameters: schema(
      {
        'questions': list(
          object(
            {
              'question': text(),
              'choices': list(text(), null, max: _maxChoices),
              'multi_select': flag('Whether several choices may be picked.'),
            },
            required: ['question'],
          ),
          'The questions, in order.',
          min: 1,
          max: _maxQuestions,
        ),
      },
      required: ['questions'],
    ),
    toolset: 'planning',
    isEager: true,
    // The prompt has a deadline of its own, which the user can change.
    timeout: const Duration(days: 2),
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.group,
    },
  );

  /// Small models often send a question without choices as plain text.
  static List<JsonMap> _questionsIn(JsonMap arguments) => [
    for (final item in arguments.list('questions'))
      if (item is String) {'question': item} else ?asJsonMap(item),
  ];

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: [
          for (final item in _questionsIn(arguments))
            item.str('question') ?? '',
        ].join('\n'),
        explanation: say('Asks you something.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final questions = <ClarifyQuestion>[];
    for (final item in _questionsIn(arguments)) {
      final question = item.text('question')?.trim();
      if (question == null) continue;
      questions.add(
        ClarifyQuestion(
          id: 'q${questions.length + 1}',
          text: question,
          choices: item
              .strings('choices')
              .map((choice) => choice.trim())
              .where((choice) => choice.isNotEmpty)
              .toSet()
              .take(_maxChoices)
              .toList(),
          allowsSeveral: item.flag('multi_select'),
        ),
      );
    }
    if (questions.isEmpty) throw const ToolFailure('There is no question.');
    if (questions.length > _maxQuestions) {
      throw const ToolFailure('At most 5 questions at a time.');
    }
    final reply = await _kernel.gate.askQuestions(context, questions);
    final isTimeOver = reply?.isTimeOver ?? true;
    final given = reply?.answers ?? const <String, String>{};
    final answers = {
      for (final MapEntry(:key, :value) in given.entries)
        if (value.trim().isNotEmpty) key: value,
    };
    final outcome = isTimeOver
        ? timedOut
        : answers.isEmpty
        ? cancelled
        : 'submitted';
    return ToolResult(
      text: canonicalJson({
        'outcome': outcome,
        'responses': [
          for (final question in questions)
            {
              'question': question.text,
              'status': answers.containsKey(question.id)
                  ? 'answered'
                  : isTimeOver && !given.containsKey(question.id)
                  ? 'unanswered'
                  : 'skipped',
              'user_response': _response(question, answers[question.id]),
            },
        ],
        if (isTimeOver)
          'note':
              '${answers.isEmpty ? 'Nobody answered.' : 'Nobody answered the '
                        'others in time. Keep to the answers there are.'} '
              'Go on with a sensible choice that is easy to '
              'change, and say which one, or stop and say what you need.',
        if (outcome == cancelled)
          'note': 'The user will write something else. End your turn.',
      }),
      summary: switch (outcome) {
        'submitted' => context.say('Answered'),
        'cancelled' => context.say('Skipped'),
        _ when answers.isNotEmpty => context.say('Answered in part'),
        _ => context.say('No answer'),
      },
    );
  }

  /// Several choices arrive as a JSON list from some clients and as a line from
  /// others. The agent, and the card in the chat, always get a list.
  static Object? _response(ClarifyQuestion question, String? answer) {
    if (answer == null || !question.allowsSeveral) return answer;
    try {
      if (jsonDecode(answer) case final List<Object?> several) return several;
    } on FormatException {
      // Words, not a list.
    }
    return [answer];
  }
}
