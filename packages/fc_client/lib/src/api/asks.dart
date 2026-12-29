import 'package:meta/meta.dart';

import 'chat.dart';

/// Something an agent wants from the user before it goes on.
@immutable
sealed class Ask {
  const Ask({
    required this.id,
    required this.chat,
    this.askedAt,
    this.expiresAt,
  });

  /// Unique within the machine of [chat].
  final String id;
  final ChatRef chat;
  final DateTime? askedAt;

  /// When the machine gives up waiting, which counts as "no".
  final DateTime? expiresAt;
}

enum ApprovalChoice {
  once,

  /// For the rest of this chat.
  chat,

  /// From now on.
  always,
  deny,
}

/// What kind of thing an agent wants to do; decides about the picture and the
/// words of the card.
enum ApprovalSubject {
  command,
  message,
  file,
  webRequest,
  purchase,
  phone,
  settings,
  other,
}

/// "May I do this?"
final class ApprovalAsk extends Ask {
  const ApprovalAsk({
    required super.id,
    required super.chat,
    super.askedAt,
    super.expiresAt,
    this.subject = ApprovalSubject.other,
    this.toolName,
    this.toolAction,
    this.action = '',
    this.content,
    this.explanation,
    this.recipients = const [],
    this.path,
    this.diff,
    this.site,
    this.runsOn,
    this.reason,
    this.canBeUndone,
    this.choices = const [ApprovalChoice.once, ApprovalChoice.deny],
    this.alwaysCovers,
    this.items = const [],
    this.goesOnInApp = false,
  });

  final ApprovalSubject subject;
  final String? toolName;

  /// Which of the things a tool can do, such as `create` of `calendar`. Null for
  /// tools that do one thing, and for machines that do not say.
  final String? toolAction;

  /// Exactly what will happen: the command, the text of the message, the
  /// address. Shown as it is and never shortened without saying so.
  final String action;

  /// What [action] says beyond [toolAction] and the fields here, such as only
  /// the text of the message. For a card that has words of its own for
  /// [toolAction] and shows the other fields. Null when the machine does not
  /// say, and then only [action] is complete.
  final String? content;

  /// The same in a sentence, as written by the machine.
  final String? explanation;

  /// Who gets the message or the money.
  final List<String> recipients;

  /// File that is changed.
  final String? path;

  /// The change, as a unified diff.
  final String? diff;

  /// The web site or server it is about.
  final String? site;

  /// Where it happens, if that is not the machine itself: a server or a
  /// sandbox.
  final String? runsOn;

  /// Why the machine asks, such as that the text of a web page is involved.
  final String? reason;

  /// Null when unknown.
  final bool? canBeUndone;

  /// Those the machine accepts, in the order in which they are offered.
  final List<ApprovalChoice> choices;

  /// What [ApprovalChoice.always] would allow, such as `git push *`.
  final String? alwaysCovers;

  /// Several things that are asked together. Empty for a single one.
  final List<ApprovalItem> items;

  /// Whether what is allowed appears in the app on the phone where the agent
  /// runs, where the user does the rest. The phone takes a yes only while the
  /// app is on its screen.
  final bool goesOnInApp;
}

@immutable
final class ApprovalItem {
  const ApprovalItem({required this.name, required this.summary});

  final String name;
  final String summary;
}

/// One or more questions that are answered together.
final class QuestionAsk extends Ask {
  const QuestionAsk({
    required super.id,
    required super.chat,
    required this.questions,
    this.given = const {},
    super.askedAt,
    super.expiresAt,
  });

  final List<Question> questions;

  /// What has been answered already, perhaps on another client, by the id of the
  /// question. The agent goes on when all are answered, and until then the user
  /// may choose something else.
  final Map<String, List<String>> given;
}

@immutable
final class Question {
  const Question({
    required this.id,
    required this.text,
    this.choices = const [],
    this.allowsSeveral = false,
    this.allowsOther = true,
    this.isSecret = false,
  });

  final String id;
  final String text;

  /// Empty for a question that is answered with text.
  final List<QuestionChoice> choices;
  final bool allowsSeveral;

  /// The user may write an answer that is not among [choices].
  final bool allowsOther;

  /// The answer is a password or a key. It is never kept or shown again.
  final bool isSecret;
}

@immutable
final class QuestionChoice {
  const QuestionChoice({
    required this.value,
    this.detail,
    this.isRecommended = false,
  });

  final String value;
  final String? detail;
  final bool isRecommended;
}

/// What came of an answer.
enum AskOutcome {
  /// The machine has it.
  accepted,

  /// Somebody else was faster, or the agent does not wait any more.
  tooLate,
}
