import 'package:fc_core/fc_core.dart' show Moments, Phrases;
import 'package:fc_runtime/fc_runtime.dart'
    show ActionFacts, ToolActionSummary, movedIn;

import 'local_zone.dart';
import 'output.dart';

/// What the answer *always* would allow: [scope] tells such calls apart, and
/// [label] says it in words that stand alone, such as "adding contacts".
typedef Always = ({String scope, String label});

/// What the user reads when they decide about a call, in the language of [say].
///
/// [deed] is the action without its details, such as `Delete an event`. The app
/// has words of its own for it, so [lines] and [body] must tell the rest without
/// it. [lines] are made with [quoted] and [detail], which keep text of others
/// from looking like a line of ours. [body] is the text that is sent or shown;
/// it stands alone where there are no lines.
///
/// [grants] and [isDecidedOnPhone] are as in [ToolActionSummary].
/// [standsAfterStrangers] is for
/// what the agent can only do after it read what others wrote: the card then
/// says that *always* counts all the same.
///
/// The action also goes into notices and to other clients, so what is long is cut
/// there, unless it [isWhole]. The facts have all of it.
ToolActionSummary card(
  Phrases say,
  String deed, {
  required String explanation,
  String? operation,
  List<String?> lines = const [],
  String? body,
  List<String> recipients = const [],
  List<String> files = const [],
  String? site,
  bool? canBeUndone,
  Always? always,
  Map<String, String> grants = const {},
  bool isDecidedOnPhone = false,
  bool standsAfterStrangers = false,
  bool isWhole = false,
  String? obstacle,
}) {
  final own = lines.nonNulls.toList();
  final bodyLine = detail(
    say,
    body,
    (text) => say('Text: {text}', {'text': text}),
  );
  final names = files.isEmpty
      ? null
      : say.list(files.map((file) => oneLineOf(file, 200)));
  final facts = [
    if (recipients.isNotEmpty) say('To: {who}', {'who': say.list(recipients)}),
    if (site != null) say('Site: {site}', {'site': oneLineOf(site, 300)}),
    if (names != null) say('Files: {names}', {'names': names}),
  ];
  final details = [...own, ?bodyLine].join('\n');
  final short = isWhole
      ? details
      : [
          for (final line in own) _shortened(say, line, 4000),
          if (bodyLine != null) _shortened(say, bodyLine, 8000),
        ].join('\n');
  final isNamed = facts.isEmpty && details.startsWith('“');
  return ToolActionSummary(
    action: isNamed
        ? say('{deed}: {details}', {'deed': deed, 'details': short})
        : [deed, ...facts, if (short.isNotEmpty) short].join('\n'),
    explanation: standsAfterStrangers && always != null
        ? '$explanation ${say('“Always” counts here also after the agent has read what others wrote.')}'
        : explanation,
    scope: always?.scope,
    scopeLabel: always?.label,
    grants: grants,
    isDecidedOnPhone: isDecidedOnPhone,
    standsAfterStrangers: standsAfterStrangers && always != null,
    obstacle: obstacle,
    facts: ActionFacts(
      operation: operation,
      content: details.isEmpty && facts.isEmpty
          ? null
          : own.isEmpty && body != null
          ? body
          : details,
      recipients: recipients,
      path: names,
      site: site,
      canBeUndone: canBeUndone,
    ),
  );
}

/// A name somebody chose, on one line and in quotes it cannot close.
String quoted(String text, {int max = 200}) =>
    '“${oneLineOf(text, max).replaceAll(RegExp('[“”]'), "'")}”';

/// [text] put into a [line] with a label, such as `Place: Berlin`, with further
/// lines moved in. Null without a text.
String? detail(Phrases say, String? text, String Function(String text) line) =>
    text == null || text.trim().isEmpty
    ? null
    : line(movedIn(text.trim(), maxLength: text.length, say: say));

/// [line] without its middle when it is longer than [max]. What [movedIn] did to
/// it is done again, so that the words about the gap are moved in as well.
String _shortened(Phrases say, String line, int max) => line.length <= max
    ? line
    : movedIn(line.replaceAll('\n    ', '\n'), maxLength: max, say: say);

/// How to say what becomes of a field.
typedef FieldWords = ({
  String isRemoved,
  String Function(String text) becomes,
  String Function(String text) was,
});

/// What becomes of a field: nothing when [next] is null, and it is removed when
/// [next] is empty. [before] is what it holds now.
List<String> changed(
  Phrases say,
  String? next,
  String? before,
  FieldWords words,
) {
  final was = present(before?.trim());
  if (next == null || next == was) return const [];
  return [
    if (next.isEmpty) words.isRemoved else ?detail(say, next, words.becomes),
    ?detail(say, was, words.was),
  ];
}

/// Said when the phone does not know what the arguments name, so that only the
/// word of the agent stands on the card.
String unknownToPhone(Phrases say) =>
    say('The phone could not look this up. It shows what the agent wrote.');

/// `Tue 5 Jan 2027`.
String shownDay(Phrases say, DateTime instant, LocalZone zone) =>
    say.formats.day(zone.wallAt(instant));

/// `Tue 5 Jan 2027, 10:00`.
String shownTime(Phrases say, DateTime instant, LocalZone zone) =>
    say.moment(zone.wallAt(instant));

/// `Tue 5 Jan 2027, 10:00 to Wed 6 Jan 2027, 10:00`.
String shownPeriod(Phrases say, DateTime start, DateTime end, LocalZone zone) =>
    _fromTo(say, shownTime(say, start, zone), shownTime(say, end, zone));

/// `Tue 5 Jan 2027, 10:00 to 11:00`. The [end] of whole days is the midnight
/// after the last one.
String shownSpan(
  Phrases say,
  DateTime start,
  DateTime end,
  LocalZone zone, {
  bool isAllDay = false,
}) {
  final first = shownDay(say, start, zone);
  if (isAllDay) {
    final last = end.subtract(const Duration(hours: 1));
    final until = last.isAfter(start) ? shownDay(say, last, zone) : first;
    return until == first
        ? say('{day}, all day', {'day': first})
        : say('{from} to {to}, all day', {'from': first, 'to': until});
  }
  if (!end.isAfter(start)) return shownTime(say, start, zone);
  return _fromTo(
    say,
    shownTime(say, start, zone),
    shownDay(say, end, zone) == first
        ? say.formats.time(zone.wallAt(end))
        : shownTime(say, end, zone),
  );
}

String _fromTo(Phrases say, String from, String to) =>
    say('{from} to {to}', {'from': from, 'to': to});
