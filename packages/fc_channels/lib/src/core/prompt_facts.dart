import 'package:fc_runtime/fc_runtime.dart'
    show findZone, wallClock, wrapUntrusted;

import '../adapter/channel_event.dart';
import 'quoted_files.dart';
import 'text.dart';
import 'thread_context.dart';

/// A message of a group that did not address the agent.
typedef OverheardMessage = ({String author, String text});

const int _quoteLength = 2000;
const int _overheardLength = 500;
const int _beginningLength = 60;

/// How long a message may have been on its way before the agent has to know. The
/// same time apart, two messages were not written together.
const Duration _onItsWay = Duration(minutes: 10);

/// Whether [message] was written so long before [now] that "in 20 minutes" in it
/// means something else by now. In groups nobody counts on that, and what is
/// older than an hour is not read there.
bool isLate(MessageReceived message, DateTime now) =>
    message.chat.kind != ChatKind.group &&
    now.difference(message.at) > _onItsWay;

/// What the model should know about [messages], which become one prompt, besides
/// their text: where they come from, what each of them answers and with which
/// files, when it was written if that was not [now], what was forwarded with
/// them, what was said before and which files are missing.
///
/// What others than the sender wrote goes into the block the runtime uses for
/// text of strangers, which makes the agent ask before it acts on it. In a group
/// and in the chat with a stranger that is everything. The name of a sender whom
/// the owner has let in is worth as much as the message itself.
///
/// [isWrittenToOwner] says that somebody else wrote to the account that the owner
/// uses themselves. [isFollowUp] says that nothing in it shows whom it is meant
/// for. [quotedFiles] has the files of each message that is answered, by its id.
/// [corrected] is what the message said before its sender changed it. [timeZone]
/// is where the owner is.
String promptFacts({
  required String channelName,
  required List<MessageReceived> messages,
  required DateTime now,
  String? timeZone,
  Map<String, QuotedFileNotes> quotedFiles = const {},
  List<ForwardedMessage> forwarded = const [],
  ThreadContext? thread,
  List<OverheardMessage> overheard = const [],
  List<String> missingFiles = const [],
  bool isWrittenToOwner = false,
  bool isFollowUp = false,
  String? corrected,
}) {
  final MessageReceived(:chat, :sender) = messages.last;
  final isGroup = chat.kind == ChatKind.group;
  final isByOthers = chat.kind != ChatKind.direct;
  final quotes = _quotesOf(messages, quotedFiles);
  final missing = missingFiles.isEmpty
      ? null
      : [
          'Files that came with it and were not downloaded:',
          for (final file in missingFiles) '  ${oneLine(file)}',
        ].join('\n');
  final inThread = threadFacts(thread, isDirect: chat.kind == ChatKind.direct);
  final bySender = [
    'Sender: ${_nameOf(sender)}',
    if (chat.title?.trim() case final title? when title.isNotEmpty)
      '${isGroup ? 'Group' : 'Chat'}: ${_line(title)}',
    ?inThread.bySender,
    if (corrected != null) correctionOf(corrected),
    if (forwarded.isEmpty) ?missing,
    for (final (:isTrusted, :text) in quotes)
      if (isTrusted) text,
    ..._timesOf(messages, now: now, timeZone: timeZone),
  ];
  final byOthers = [
    ?inThread.byOthers,
    for (final (:isTrusted, :text) in quotes)
      if (!isTrusted) text,
    for (final ForwardedMessage(:text, :authorName) in forwarded)
      [
        'The sender forwarded a message of ',
        _line(authorName ?? 'somebody else'),
        if (text.trim().isEmpty)
          ', which has no text.'
        else
          ':\n${_indent(text)}',
      ].join(),
    // Their names may come from whoever sent them first.
    if (forwarded.isNotEmpty) ?missing,
    if (overheard.isNotEmpty)
      [
        'Said in the group before, without addressing you:',
        for (final (:author, :text) in overheard)
          '  ${_line(author)}: ${shorten(oneLine(text), _overheardLength)}',
      ].join('\n'),
  ];
  final untrusted = [if (isByOthers) ...bySender, ...byOthers];
  return [
    'This message came through $channelName, from '
        '${isGroup ? 'a group' : 'a direct chat'}. Your answer is sent there.',
    if (isWrittenToOwner)
      'It came to the own account of your owner, so whoever wrote it may expect '
          'them. You answer as their assistant, never as if you were them.',
    if (isFollowUp)
      'It does not mention you, but the last answer of yours in this thread was '
          'to this person. If it is meant for somebody else or needs no answer, '
          'reply with exactly [SILENT], and nothing is sent.',
    if (thread?.isUnreadable ?? false)
      'This is a thread, and what was written in it before could not be read. '
          'Ask when you need it.',
    if (!isByOthers) ...bySender,
    // Last, so that nothing in it can pass for a line of ours.
    if (untrusted.isNotEmpty)
      wrapUntrusted(untrusted.join('\n'), source: channelName),
  ].join('\n');
}

/// Says that a message only changes one that is known, which said [before].
String correctionOf(String before) => [
  'They changed the words of a message that they had sent to you before. What '
      'follows is the whole message as it is now. It takes the place of the old '
      'one and is no second request, so put right what you did because of the '
      'old words. Before, it ',
  if (before.trim().isEmpty)
    'had no text.'
  else
    'said:\n${_indent(shorten(before.trim(), _quoteLength))}',
].join();

/// What the [messages] answer. Each answer is named with its question: two of
/// them can say "Yes", and to different ones.
List<({bool isTrusted, String text})> _quotesOf(
  List<MessageReceived> messages,
  Map<String, QuotedFileNotes> files,
) {
  final quotes = <({bool isTrusted, String text})>[];
  QuotedMessage? last;
  for (final (index, message) in messages.indexed) {
    final quoted = message.quoted;
    // The photos of an album all answer the same.
    if (quoted == null || quoted.id == last?.id && quoted.text == last?.text) {
      continue;
    }
    last = quoted;
    final text = quoted.text.trim();
    quotes.add((
      isTrusted: quoted.isOurs || quoted.isBySender,
      text: [
        _named(messages, index),
        if (quoted.isOurs)
          ' answers a message of yours'
        else if (quoted.isBySender)
          ' answers an earlier message of the same person'
        else
          ' answers a message of ${_line(quoted.authorName ?? 'somebody')}',
        if (text.isEmpty) '.' else ':\n${_indent(shorten(text, _quoteLength))}',
        ?_filesOf(files[quoted.id]),
      ].join(),
    ));
  }
  return quotes;
}

String? _filesOf(QuotedFileNotes? notes) => notes == null
    ? null
    : [
        for (final (what, files) in [
          (
            'attached to this message, after those of the sender',
            notes.attached,
          ),
          ('in this conversation already', notes.present),
          ('not here', notes.missing),
        ])
          if (files.isNotEmpty)
            '\nFiles of the message it answers, which are $what:\n'
                '${files.map((file) => '  ${oneLine(file)}').join('\n')}',
      ].join();

/// When the [messages] were written, if one of them [isLate]. What was written
/// together is told once.
List<String> _timesOf(
  List<MessageReceived> messages, {
  required DateTime now,
  required String? timeZone,
}) {
  if (!messages.any((message) => isLate(message, now))) return const [];
  final zone = timeZone == null ? null : findZone(timeZone);
  String two(int value) => value.toString().padLeft(2, '0');
  final times = <String>[];
  DateTime? told;
  for (final (index, message) in messages.indexed) {
    if (told != null && message.at.difference(told).abs() <= _onItsWay) {
      continue;
    }
    told = message.at;
    final at = zone == null ? told.toUtc() : wallClock(told, zone);
    times.add(
      [
        _named(messages, index),
        ' was written at ${two(at.hour)}:${two(at.minute)} on ${at.year}-',
        '${two(at.month)}-${two(at.day)} (${zone == null ? 'UTC' : timeZone})',
        if (isLate(message, now))
          ', ${_span(now.difference(told))} before it reached you',
        '.',
      ].join(),
    );
  }
  return [
    ...times,
    'Words such as "in 20 minutes" or "today" count from then, not from now.',
  ];
}

String _span(Duration time) => switch ((time + _halfAnHour).inHours) {
  _ when time.inMinutes < 90 => '${time.inMinutes} minutes',
  final hours => '$hours hours',
};

const Duration _halfAnHour = Duration(minutes: 30);

/// Begins a sentence about one of [messages], so that nobody can take it for
/// another.
String _named(List<MessageReceived> messages, int index) {
  if (messages.length == 1) return 'It';
  final text = oneLine(messages[index].text);
  return text.isEmpty
      ? 'Message ${index + 1}, which has no text,'
      : 'Message ${index + 1}, which begins with '
            '"${shorten(text, _beginningLength)}",';
}

String _nameOf(SenderRef sender) => [
  if (sender.name?.trim() case final name? when name.isNotEmpty) _line(name),
  if (sender.handle?.trim() case final handle? when handle.isNotEmpty)
    '(${_line(handle)})',
  'id ${_line(sender.id)}',
].join(' ');

String _line(String text) => shorten(oneLine(text), 100);

String _indent(String text) =>
    text.split('\n').map((line) => '  $line').join('\n');
