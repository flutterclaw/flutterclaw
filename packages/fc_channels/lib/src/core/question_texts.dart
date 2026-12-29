import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'text.dart';

/// What the owner reads before allowing something: exactly what will happen, in
/// a code block so that nothing in it is taken for formatting.
String approvalText(
  ApprovalPrompt prompt,
  Phrases say, {
  required bool hasButtons,
}) {
  // Reordered or invisible characters would show something else than what is
  // going to happen.
  final action = prompt.action.trim().replaceAllMapped(
    hiddenCharacters,
    (match) =>
        '[U+${match[0]!.runes.first.toRadixString(16).toUpperCase().padLeft(4, '0')}]',
  );
  final fence = _fenceFor(action);
  final offersAlways =
      prompt.canBeAllowedInChats &&
      prompt.choices.contains(ApprovalChoice.always);
  return [
    prompt.goesOnInApp ? say('I need you for this:') : say('May I do this?'),
    '$fence\n$action\n$fence',
    if (prompt.explanation.trim().isNotEmpty) prompt.explanation.trim(),
    if (prompt.scopeLabel case final label?
        when offersAlways && label.isNotEmpty)
      say('“Always” also allows: {label}', {'label': label}),
    if (!prompt.canBeAllowedInChats) ...[
      whyNotHere(prompt, say),
      if (!hasButtons) say('To refuse, answer with /deny.'),
    ] else if (!hasButtons)
      switch (prompt.typedCode) {
        final code? when offersAlways => say(
          'Answer with /approve {code}, /approve {code} always or /deny.',
          {'code': code},
        ),
        final code? => say('Answer with /approve {code} or /deny.', {
          'code': code,
        }),
        null when offersAlways => say(
          'Answer with /approve, /approve always or /deny.',
        ),
        null => say('Answer with /approve or /deny.'),
      },
  ].join('\n\n');
}

/// Why nobody can allow [prompt] in a chat.
String whyNotHere(ApprovalPrompt prompt, Phrases say) => prompt.goesOnInApp
    ? goesOnInApp(say)
    : prompt.isDecidedOnPhone
    ? onlyOnPhone(say)
    : onlyForApp(say);

/// Why the owner has to be at the phone for it.
String onlyOnPhone(Phrases say) => say(
  'You can only allow this on the phone itself, in the FlutterClaw app or on '
  'the bar above the other apps.',
);

String goesOnInApp(Phrases say) => say(
  'Open FlutterClaw on the phone where I run. It waits for you there, and it '
  'cannot be done in this chat.',
);

/// Why a chat cannot allow anything while an agent could be the one who taps
/// there.
String onlyForApp(Phrases say) => say(
  'An agent is using an app on the phone with which it could answer for you, '
  'so this can only be allowed in the FlutterClaw app or on the bar above the '
  'other apps.',
);

/// Longer than any run of backticks inside [text].
String _fenceFor(String text) {
  var longest = 2;
  for (final match in RegExp('`{3,}').allMatches(text)) {
    if (match[0]!.length > longest) longest = match[0]!.length;
  }
  return '`' * (longest + 1);
}

String approvalOutcome(PromptSettled event, Phrases say) => switch (event.by) {
  PromptSettledBy.timeout => say('Not allowed: nobody answered in time.'),
  PromptSettledBy.stop => say('Not needed any more.'),
  PromptSettledBy.policy => say('Not allowed.'),
  PromptSettledBy.answer => switch (event.choice) {
    ApprovalChoice.once => say('Allowed once.'),
    ApprovalChoice.session => say('Allowed for this chat.'),
    ApprovalChoice.always => say('Always allowed.'),
    ApprovalChoice.deny || null => say('Not allowed.'),
  },
};

/// A question of the agent. The choices are listed when there are no buttons or
/// when they are too long for one.
String questionText(
  ClarifyQuestion question,
  Phrases say, {
  required int number,
  required int total,
  required bool hasButtons,
}) {
  final ClarifyQuestion(:text, :choices) = question;
  final isListed = !hasButtons || !fitButtons(choices);
  return [
    total > 1
        ? say('{question} ({number}/{total})', {
            'question': text,
            'number': number,
            'total': total,
          })
        : text,
    if (choices.isNotEmpty && isListed)
      [for (final (index, choice) in choices.indexed) '${index + 1}. $choice']
          .join('\n'),
    if (choices.isNotEmpty && !hasButtons)
      question.allowsSeveral
          ? say('Answer with one or more numbers, or in your own words.')
          : say('Answer with a number, or in your own words.'),
  ].join('\n\n');
}

/// Phones cut longer labels off.
bool fitButtons(List<String> choices) =>
    choices.every((choice) => choice.length <= 32);

/// Reads [text] as an answer: numbers stand for the choices in the list, and
/// everything else is taken as it is.
String readAnswer(ClarifyQuestion question, String text) {
  final answer = text.trim();
  final choices = question.choices;
  if (choices.isEmpty) return answer;
  final parts = answer
      .split(RegExp(r'[\s,;.)]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  final numbers = [
    for (final part in parts)
      if (int.tryParse(part) case final number?
          when number >= 1 && number <= choices.length)
        number,
  ];
  final areNumbers = numbers.isNotEmpty && numbers.length == parts.length;
  if (areNumbers && (question.allowsSeveral || numbers.length == 1)) {
    return [for (final number in numbers.toSet()) choices[number - 1]]
        .join(', ');
  }
  return choices
          .where((choice) => choice.toLowerCase() == answer.toLowerCase())
          .firstOrNull ??
      answer;
}
