import 'package:fc_mail/fc_mail.dart';

import '../../kernel/zones.dart';
import '../text_window.dart';
import 'mail_ids.dart';

/// What a message is called on a card.
typedef MailTitle = ({String subject, String from});

/// The emails the agent has seen since the app was started, so that a card can
/// name them without asking the server again.
final class KnownMails {
  static const int _max = 2000;

  final Map<String, MailTitle> _titles = {};

  MailTitle? operator [](MailId id) => _titles['$id'];

  void add(MailId id, MailHead head) {
    _titles.remove('$id');
    _titles['$id'] = titleOf(head);
    if (_titles.length > _max) _titles.remove(_titles.keys.first);
  }

  static MailTitle titleOf(MailHead head) => (
    subject: oneLine(head.headers.subject, 200),
    from: peopleIn(head.headers, 'from'),
  );
}

/// The people in the header [name], as text for a line.
String peopleIn(MailHeaders headers, String name) =>
    oneLine(headers.addresses(name).take(20).join(', '), 500);

/// An email in a list for the model.
String mailLine(MailHead head, MailId id, String? zone) {
  final subject = oneLine(head.headers.subject, 200);
  return [
    '- id: $id',
    if (head.headers.date case final date?) mailTime(date, zone),
    if (!head.isRead) 'unread',
    if (head.isFlagged) 'flagged',
    if (head.isAnswered) 'answered',
    if (head.hasFiles) 'has files',
    peopleIn(head.headers, 'from'),
    if (subject.isEmpty) '(no subject)' else subject,
  ].join(' | ');
}

/// [date] on the clock of the phone, as `2027-01-31 08:05`.
String mailTime(DateTime date, String? zone) => wallClock(
  date,
  zoneOrUtc(zone),
).toIso8601String().substring(0, 16).replaceFirst('T', ' ');
