import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show Moments;

import '../shown_language.dart';

ApprovalAsk calendarAsk(ChatRef chat, DateTime now) => ApprovalAsk(
  id: 'ask-dentist',
  chat: chat,
  askedAt: now.subtract(const Duration(minutes: 6)),
  subject: ApprovalSubject.phone,
  toolName: 'calendar',
  toolAction: 'create',
  action: shownText(
    'Dentist · Fri, Mar 20, 2026, 9:00\u202fAM to 10:00\u202fAM',
    (say) {
      final span = say('{from} to {to}', {
        'from': say.moment(DateTime(2026, 3, 20, 9)),
        'to': say.formats.time(DateTime(2026, 3, 20, 10)),
      });
      return 'Dentist · $span';
    },
  ),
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
