import 'package:fc_client/fc_client.dart';

import '../shown_language.dart';

ApprovalAsk calendarAsk(ChatRef chat, DateTime now) => ApprovalAsk(
  id: 'ask-dentist',
  chat: chat,
  askedAt: now.subtract(const Duration(minutes: 6)),
  subject: ApprovalSubject.phone,
  toolName: 'calendar',
  toolAction: 'create',
  action: shownText('Dentist · Friday, March 20, 9:00–10:00', (say) {
    final day = DateTime(2026, 3, 20);
    final from = say.formats.time(day.copyWith(hour: 9));
    final to = say.formats.time(day.copyWith(hour: 10));
    return 'Dentist · ${say.formats.day(day)}, $from–$to';
  }),
  canBeUndone: true,
  choices: const [
    ApprovalChoice.once,
    ApprovalChoice.chat,
    ApprovalChoice.always,
    ApprovalChoice.deny,
  ],
);

ApprovalAsk pushAsk(ChatRef chat, DateTime now) => ApprovalAsk(
  id: 'ask-push',
  chat: chat,
  askedAt: now.subtract(const Duration(minutes: 26)),
  expiresAt: now.add(const Duration(minutes: 4)),
  subject: ApprovalSubject.command,
  toolName: 'terminal',
  action: 'git push origin main',
  reason: shownText(
    'It changes something outside of this machine.',
    (say) => say('This command sends data to a server.'),
  ),
  canBeUndone: false,
  choices: const [
    ApprovalChoice.once,
    ApprovalChoice.chat,
    ApprovalChoice.always,
    ApprovalChoice.deny,
  ],
  alwaysCovers: 'git push *',
);

QuestionAsk dinnerAsk(ChatRef chat, DateTime now) => QuestionAsk(
  id: 'ask-dinner',
  chat: chat,
  askedAt: now.subtract(const Duration(minutes: 23)),
  questions: const [
    Question(
      id: 'q1',
      text: 'Is there something that somebody does not eat?',
      allowsSeveral: true,
      choices: [
        QuestionChoice(value: 'No meat'),
        QuestionChoice(value: 'No fish'),
        QuestionChoice(value: 'No nuts'),
        QuestionChoice(value: 'Everybody eats everything'),
      ],
    ),
    Question(
      id: 'q2',
      text: 'How much time do you want to spend in the kitchen?',
      choices: [
        QuestionChoice(
          value: 'An hour',
          detail: 'The oven does the rest',
          isRecommended: true,
        ),
        QuestionChoice(value: 'The whole afternoon'),
      ],
    ),
  ],
);
