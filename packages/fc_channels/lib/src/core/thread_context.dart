import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/thread_history.dart';
import 'chat_origin.dart';
import 'outlets.dart';
import 'text.dart';

final Logger _log = Logger('fc.channels.threads');

/// What a conversation that begins in a thread is told of it.
@immutable
final class ThreadContext {
  const ThreadContext(
    this.messages, {
    this.isCut = false,
    this.leavesPeopleOut = false,
  }) : isUnreadable = false;

  /// The messenger did not say what stands there.
  const ThreadContext.unreadable()
    : messages = const [],
      isCut = false,
      leavesPeopleOut = false,
      isUnreadable = true;

  /// Oldest first.
  final List<EarlierMessage> messages;

  /// Whether messages are missing after the first one.
  final bool isCut;

  /// Whether messages of people are missing who may not write to the agent.
  final bool leavesPeopleOut;
  final bool isUnreadable;

  bool contains(String id) => messages.any((message) => message.id == id);
}

/// Reads a thread once, when the agent begins to talk in it: a thread is a
/// conversation of its own, and what stands above is what it is about.
final class ThreadReader {
  ThreadReader(this._runtime, this._outlets, {required this._mayWrite});

  /// The answer waits for it.
  static const Duration _patience = Duration(seconds: 4);

  static const int _maxMessages = 30;
  static const int _maxLength = 8000;

  final ClawRuntime _runtime;
  final Outlets _outlets;

  /// Whether the agent would listen to somebody in a chat.
  final bool Function(ChatRef chat, SenderRef sender) _mayWrite;

  /// What stands above [message]. Null without a thread, when the messenger
  /// cannot be asked, and when nothing stands there.
  Future<ThreadContext?> above(
    MessageReceived message, {
    required String channel,
    required CancelToken cancel,
  }) async {
    final MessageReceived(:chat, :sender) = message;
    final thread = chat.threadId;
    if (thread == null || chat.kind == ChatKind.stranger) return null;
    // The runtime tells it with the message, and knows whose words are in it.
    final isOfAgent = _runtime.deliveries.hasSent(
      thread,
      channel: channel,
      chatIds: {
        chat.id,
        if (chat.kind == ChatKind.direct) ...[sender.id, ...sender.aliases],
      },
    );
    // Whatever was written below it began a conversation that is still there.
    if (isOfAgent && chat.kind == ChatKind.direct) return null;
    final earlier = await _ask(message, channel, cancel);
    if (earlier == null) return const ThreadContext.unreadable();
    final wanted = [
      for (final it in earlier)
        if (it.text.trim().isNotEmpty && !(isOfAgent && it.id == thread)) it,
    ];
    final heard = [
      for (final it in wanted)
        if (it.sender case final by? when !_mayWrite(chat, by)) null else it,
    ].nonNulls.toList();
    final leavesPeopleOut = heard.length < wanted.length;
    if (heard.isEmpty && !leavesPeopleOut) return null;
    final kept = _cut(heard, thread);
    return ThreadContext(
      kept,
      isCut: kept.length < heard.length,
      leavesPeopleOut: leavesPeopleOut,
    );
  }

  /// Null when the messenger does not say, or not in time.
  Future<List<EarlierMessage>?> _ask(
    MessageReceived message,
    String channel,
    CancelToken cancel,
  ) async {
    final asking = cancel.child();
    final timer = Timer(_patience, () => asking.cancel('too slow'));
    try {
      return await _outlets.read(channel, (adapter, cancel) async {
        if (adapter case final ReadsThreads adapter) {
          return adapter.earlierThan(message, cancel: cancel);
        }
        return const <EarlierMessage>[];
      }, cancel: asking);
    } on ChannelProblem catch (problem) {
      _log.info('$channel: a thread was not read: $problem');
      return null;
    } on CancelledException {
      cancel.throwIfCancelled();
      _log.info('$channel: a thread was not read in time');
      return null;
    } finally {
      timer.cancel();
      asking.dispose();
    }
  }

  /// The message the thread hangs on and the latest others.
  static List<EarlierMessage> _cut(List<EarlierMessage> all, String thread) {
    if (all.isEmpty) return all;
    final first = all.first;
    final kept = <EarlierMessage>[];
    var left = _maxLength - _lengthOf(first, _rootLength);
    for (final message in all.skip(1).toList().reversed) {
      left -= _lengthOf(message, _replyLength);
      if (left < 0 || kept.length >= _maxMessages - 1) break;
      kept.add(message);
    }
    return [first, ...kept.reversed];
  }

  static int _lengthOf(EarlierMessage message, int most) =>
      message.text.length < most ? message.text.length : most;
}

const int _rootLength = 2000;
const int _replyLength = 500;

/// The lines about [thread] for the model. In a [isDirect] chat, what the person
/// wrote is worth as much as their message. Everything else may hold words of
/// others: nobody can say any more what the agent had read when it wrote there.
({String? bySender, String? byOthers}) threadFacts(
  ThreadContext? thread, {
  required bool isDirect,
}) {
  if (thread == null) return (bySender: null, byOthers: null);
  bool isOfSender(EarlierMessage message) =>
      isDirect && message.sender != null && !message.hasWordsOfOthers;
  String? part(Iterable<EarlierMessage> messages, {String note = ''}) =>
      messages.isEmpty && note.isEmpty
      ? null
      : [
          'Written in this thread before, oldest first:',
          for (final message in messages)
            '  ${switch (message.sender) {
              final sender? => label(shortLabel(sender), 100),
              null => 'You (the agent)',
            }}: ${shorten(oneLine(message.text), message == thread.messages.first ? _rootLength : _replyLength)}',
          if (note.isNotEmpty) note,
        ].join('\n');
  final note = [
    if (thread.isCut) 'Older messages after the first one are left out.',
    if (thread.leavesPeopleOut)
      'Messages of people who may not write to you are left out.',
  ].join(' ');
  return (
    bySender: part(thread.messages.where(isOfSender)),
    byOthers: part(
      thread.messages.where((message) => !isOfSender(message)),
      note: note,
    ),
  );
}
