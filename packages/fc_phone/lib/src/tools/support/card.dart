import 'package:fc_runtime/fc_runtime.dart'
    show ActionFacts, ToolActionSummary, movedIn;

import 'local_zone.dart';
import 'output.dart';

/// What the answer *always* would allow: [scope] tells such calls apart, and
/// [label] says it in words that complete "Always allow …".
typedef Always = ({String scope, String label});

/// What the user reads when they decide about a call.
///
/// [deed] is the action without its details, such as `Delete an event`. The app
/// has words of its own for it, so [lines] and [body] must tell the rest without
/// it. [lines] are made with [quoted] and [detail], which keep text of others
/// from looking like a line of ours. [body] is the text that is sent or shown;
/// it stands alone where there are no lines.
ToolActionSummary card(
  String deed, {
  required String explanation,
  String? operation,
  List<String?> lines = const [],
  (String label, String text)? body,
  List<String> recipients = const [],
  List<String> files = const [],
  String? site,
  bool? canBeUndone,
  Always? always,
}) {
  final own = lines.nonNulls.toList();
  final bodyLine = body == null ? null : detail(body.$1, body.$2, max: 8000);
  final facts = [
    if (recipients.isNotEmpty) 'To: ${recipients.join(', ')}',
    if (site != null) 'Site: ${oneLineOf(site, 300)}',
    if (files.isNotEmpty) 'Files: ${_names(files)}',
  ];
  final details = [...own, ?bodyLine].join('\n');
  final isNamed = facts.isEmpty && details.startsWith('“');
  return ToolActionSummary(
    action: isNamed
        ? '$deed: $details'
        : [deed, ...facts, if (details.isNotEmpty) details].join('\n'),
    explanation: explanation,
    scope: always?.scope,
    scopeLabel: always?.label,
    facts: ActionFacts(
      operation: operation,
      content: details.isEmpty && facts.isEmpty
          ? null
          : own.isEmpty && body != null
          ? body.$2
          : details,
      recipients: recipients,
      path: files.isEmpty ? null : _names(files),
      site: site,
      canBeUndone: canBeUndone,
    ),
  );
}

String _names(List<String> files) =>
    files.map((file) => oneLineOf(file, 200)).join(', ');

/// A name somebody chose, on one line and in quotes it cannot close.
String quoted(String text, {int max = 200}) =>
    '“${oneLineOf(text, max).replaceAll(RegExp('[“”]'), "'")}”';

/// `label: text`, with further lines moved in. Null without a text.
String? detail(String label, String? text, {int max = 2000}) =>
    text == null || text.trim().isEmpty
    ? null
    : '$label: ${movedIn(text.trim(), maxLength: max)}';

/// What becomes of the field called [label]: nothing when [next] is null, and it
/// is removed when [next] is empty. [before] is what it holds now.
List<String> changed(String label, String? next, String? before) {
  final was = present(before?.trim());
  if (next == null || next == was) return const [];
  return [
    if (next.isEmpty) '$label: removed' else ?detail('$label, new', next),
    ?detail('$label, until now', was),
  ];
}

/// Said when the phone does not know what the arguments name, so that only the
/// word of the agent stands on the card.
const String unknownToPhone =
    'The phone could not look this up. It shows what the agent wrote.';

/// `Tue 5 Jan 2027`.
String shownDay(DateTime instant, LocalZone zone) {
  final wall = zone.wallAt(instant);
  return '${_weekdays[wall.weekday - 1]} ${wall.day} '
      '${_months[wall.month - 1]} ${wall.year}';
}

/// `Tue 5 Jan 2027, 10:00`.
String shownTime(DateTime instant, LocalZone zone) =>
    '${shownDay(instant, zone)}, ${_clock(instant, zone)}';

/// `Tue 5 Jan 2027, 10:00 to 11:00`. The [end] of whole days is the midnight
/// after the last one.
String shownSpan(
  DateTime start,
  DateTime end,
  LocalZone zone, {
  bool isAllDay = false,
}) {
  final first = shownDay(start, zone);
  if (isAllDay) {
    final last = end.subtract(const Duration(hours: 1));
    final until = last.isAfter(start) ? shownDay(last, zone) : first;
    return until == first ? '$first, all day' : '$first to $until, all day';
  }
  if (!end.isAfter(start)) return shownTime(start, zone);
  return shownDay(end, zone) == first
      ? '${shownTime(start, zone)} to ${_clock(end, zone)}'
      : '${shownTime(start, zone)} to ${shownTime(end, zone)}';
}

/// Such as `1 h 30 min`.
String shownLength(Duration length) => [
  if (length.inHours > 0) '${length.inHours} h',
  if (length.inMinutes % 60 case final minutes when minutes > 0) '$minutes min',
  if (length.inSeconds % 60 case final seconds when seconds > 0) '$seconds s',
].join(' ');

String _clock(DateTime instant, LocalZone zone) =>
    zone.wallAt(instant).toIso8601String().substring(11, 16);

const List<String> _weekdays = [
  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
];

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
