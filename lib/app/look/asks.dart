import 'package:fc_client/fc_client.dart';

import '../../words/words.dart';
import 'deeds.dart';

/// What waits, in one line: "Molty wants to change your calendar".
String whatIsAsked(Words words, String agent, Ask ask) => switch (ask) {
  ApprovalAsk() => words.wants(agent, deedOfAsk(ask), tool: ask.toolName),
  QuestionAsk(questions: [final only]) => words.revealed(only.text),
  QuestionAsk(:final questions) => words.askQuestions(agent, questions.length),
};
