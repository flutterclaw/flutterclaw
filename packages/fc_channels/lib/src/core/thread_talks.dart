import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'access_policy.dart';
import 'batcher.dart';
import 'channel_memo.dart';
import 'channel_rules.dart';

/// With whom the agent talks in which thread of a group. That person need not
/// mention it again there, until they turn to somebody else.
///
/// Only they, because every message that is taken as addressed costs an answer
/// of the model, and others often talk in the same thread.
final class ThreadTalks {
  ThreadTalks(this._memo, this._traits) {
    final json = tryDecodeJsonObject(_memo.read(_key) ?? '');
    for (final talk in json?.objects('talks') ?? const <JsonMap>[]) {
      if ((talk.str('chat'), talk.str('thread'), talk.str('with')) case (
        final chat?,
        final thread?,
        final person?,
      )) {
        _people[(chat, thread)] = person;
      }
    }
  }

  static const String _key = 'thread_talks';

  /// The one that rested longest is forgotten first.
  static const int _most = 50;

  final ChannelMemo _memo;
  final ChannelTraits _traits;

  /// The ids of the people. The latest talk is at the end.
  final Map<ChatKey, String> _people = {};

  /// [event] as it is meant: what somebody writes who talks with the agent is
  /// for the agent. Whoever is not let in stays nobody that the agent hears.
  ChannelEvent understand(ChannelEvent event, ChannelRules rules) {
    final ChannelEvent(:chat, :sender) = event;
    final key = keyOf(chat);
    if (event is! MessageReceived ||
        event.isForUs ||
        _people[key] != sender.id) {
      return event;
    }
    if (event.isForOthers) {
      _people.remove(key);
      _store();
      return event;
    }
    return needsMention(chat, rules) && mayWriteIn(chat, sender, rules)
        ? event.asFollowUp()
        : event;
  }

  /// The agent is about to answer [messages], which one person wrote in one chat.
  /// The result has the place of the answer, which can be a thread below them.
  List<MessageReceived> begin(
    List<MessageReceived> messages,
    ChannelRules rules,
  ) {
    final MessageReceived(:chat, :sender, :messageId) = messages.last;
    // A command of Slack is no message, so nothing can hang on it.
    if (!_traits.answersInThreads ||
        chat.kind != ChatKind.group ||
        chat.threadId != null ||
        messageId == null ||
        !needsMention(chat, rules)) {
      _note(chat, sender);
      return messages;
    }
    final thread = ChatRef(
      id: chat.id,
      kind: chat.kind,
      threadId: messageId,
      title: chat.title,
    );
    _note(thread, sender);
    return [for (final message in messages) message.inChat(thread)];
  }

  /// Whether the agent answered [sender] last in that thread of [chat], to which
  /// a command in [chat] cannot be addressed.
  bool isBelow(ChatRef chat, String? thread, SenderRef sender) =>
      _traits.answersInThreads &&
      chat.threadId == null &&
      thread != null &&
      _people[(chat.id, thread)] == sender.id;

  void _note(ChatRef chat, SenderRef sender) {
    if (!_traits.threadsAreTalks ||
        chat.kind != ChatKind.group ||
        chat.threadId == null) {
      return;
    }
    final key = keyOf(chat);
    final before = _people.remove(key);
    _people[key] = sender.id;
    if (before == sender.id) return;
    if (_people.length > _most) _people.remove(_people.keys.first);
    _store();
  }

  /// For another account, which is in other chats.
  void clear() => _people.clear();

  void _store() => _memo.write(
    _key,
    jsonEncode({
      'talks': [
        for (final MapEntry(key: (chat, thread), value: person)
            in _people.entries)
          {'chat': chat, 'thread': thread, 'with': person},
      ],
    }),
  );
}
