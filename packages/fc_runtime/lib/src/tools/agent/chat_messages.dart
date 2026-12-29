import '../../api/channel.dart';
import '../../api/message_change.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../../services/delivery/owners_chat.dart';
import '../tool_failure.dart';
import 'message_targets.dart';

/// A message in a chat of a messenger, with the id the agent knows it by.
final class NamedMessage {
  const NamedMessage({
    required this.id,
    required this.chat,
    required this.externalIds,
    required this.text,
    required this.at,
    required this.isOwn,
    this.hasFiles = false,
  });

  /// One of ours, such as `m12` for what came in and `3f9c2a71d0` for what went
  /// out. The ids of the messenger never go to a model, so it cannot make one up
  /// that names a message it has not seen.
  final String id;
  final KnownChat chat;

  /// Its parts, as the messenger names them.
  final List<String> externalIds;
  final String text;
  final DateTime at;

  /// Whether the agent sent it.
  final bool isOwn;
  final bool hasFiles;
}

/// The messages of the chats that an agent can react to, correct and delete.
final class ChatMessages {
  const ChatMessages(this._kernel);

  static const int _shown = 10;
  static const int _idLength = 10;
  static final RegExp _incomingId = RegExp(r'^m(\d{1,15})$');
  static final RegExp _ownId = RegExp('^[0-9a-f]{$_idLength}\$');

  final Kernel _kernel;

  /// The id that an agent is told of a message it sends.
  static String idOf(Delivery delivery) => delivery.id.substring(0, _idLength);

  /// The message [id], which has to be of [agentId] unless that is null. Throws
  /// a [ToolFailure] that says what is wrong.
  NamedMessage find(String id, {String? agentId}) {
    final name = id.trim();
    if (_incomingId.firstMatch(name)?[1] case final row?) {
      final record = _kernel.store.messages.findAnywhere(int.parse(row));
      final session = record == null
          ? null
          : _kernel.store.sessions.find(record.sessionId);
      if (record != null && session != null && _isOf(session, agentId)) {
        if (_incoming(record, session) case final message?) return message;
      }
    } else if (_ownId.hasMatch(name)) {
      final delivery = _kernel.store.deliveries.startingWith(name);
      if (delivery != null &&
          delivery.message.change == null &&
          _isSentBy(delivery, agentId)) {
        return _asItStands(delivery, _changesIn(delivery.message.target)) ??
            (throw const ToolFailure('This message was deleted already.'));
      }
    }
    throw ToolFailure(
      'There is no message "$name" that you can use here. Take the id from '
      'action "list" with the chat as target, or from the result of sending.',
    );
  }

  /// The latest message of the other side in [session], which in a turn that it
  /// started is the one being answered.
  NamedMessage? answeredIn(SessionRecord session) =>
      _incomingOf(session, limit: 1).firstOrNull;

  /// What the agent and the other side wrote lately, oldest first.
  List<NamedMessage> latest(KnownChat chat, {required String agentId}) {
    final target = chat.target;
    final session = _kernel.sessions
        .list(
          SessionQuery(
            agentId: agentId,
            sources: {target.channel},
            archived: null,
            limit: 200,
          ),
        )
        .sessions
        .where(
          (session) =>
              session.chatId == target.chatId &&
              session.threadId == target.threadId,
        )
        .firstOrNull;
    final incoming = session == null
        ? const <NamedMessage>[]
        : _incomingOf(session, limit: _shown);
    return [...incoming, ..._sentTo(target, agentId).take(_shown)]
      ..sort((a, b) => a.at.compareTo(b.at));
  }

  /// The sign of ours that is at [message] once everything that waits is done, as
  /// the messenger names it. Null without one.
  String? signAt(NamedMessage message) {
    final changes = _kernel.store.deliveries.changesIn(
      message.chat.target,
      alsoWaiting: true,
    );
    for (final Delivery(message: sent, :externalIds, :createdAt) in changes) {
      if (sent.change case final change?
          when change.act == MessageAct.react &&
              change.ids.single == message.externalIds.single &&
              !createdAt.isBefore(message.at)) {
        return change.sign.isEmpty
            ? null
            : externalIds.firstOrNull ?? change.sign;
      }
    }
    return null;
  }

  List<Delivery> _changesIn(DeliveryTarget chat) =>
      _kernel.store.deliveries.changesIn(chat);

  Iterable<NamedMessage> _sentTo(DeliveryTarget chat, String agentId) sync* {
    final changes = _changesIn(chat);
    for (final delivery in _kernel.store.deliveries.sentTo(chat)) {
      if (delivery.message.target.threadId == chat.threadId &&
          delivery.externalIds.isNotEmpty &&
          _isSentBy(delivery, agentId)) {
        if (_asItStands(delivery, changes) case final message?) yield message;
      }
    }
  }

  /// The message as people see it after [changes], which are those of its chat
  /// with the newest first. Null when it was deleted.
  ///
  /// What was done before it was sent is about another one: a bot that takes the
  /// place of another counts its messages from the beginning.
  NamedMessage? _asItStands(Delivery delivery, List<Delivery> changes) {
    String? text;
    for (final Delivery(:message, :createdAt) in changes) {
      if (createdAt.isBefore(delivery.createdAt) ||
          !delivery.externalIds.any(message.change!.ids.contains)) {
        continue;
      }
      switch (message.change!.act) {
        case MessageAct.delete:
          return null;
        case MessageAct.edit:
          text ??= message.text;
        case MessageAct.react:
          break;
      }
    }
    return NamedMessage(
      id: idOf(delivery),
      chat: _known(delivery.message.target),
      externalIds: _isThere(delivery) ? delivery.externalIds : const [],
      text: text ?? delivery.message.text,
      at: delivery.updatedAt,
      isOwn: true,
      hasFiles: delivery.message.media.isNotEmpty,
    );
  }

  static bool _isThere(Delivery delivery) =>
      delivery.status == DeliveryStatus.sent;

  List<NamedMessage> _incomingOf(SessionRecord session, {required int limit}) =>
      [
        for (final record
            in _kernel.sessions
                .messages(
                  session.id,
                  const MessageQuery(limit: 100, includeCompacted: true),
                )
                .messages
                .reversed)
          ?_incoming(record, session),
      ].take(limit).toList();

  NamedMessage? _incoming(MessageRecord record, SessionRecord session) {
    final target = chatOf(session);
    final externalId = record.externalId;
    return target == null || externalId == null || record.role != 'user'
        ? null
        : NamedMessage(
            id: 'm${record.id}',
            chat: KnownChat(
              target,
              session.contactName ?? session.title ?? target.chatId,
            ),
            externalIds: [externalId],
            text: record.displayText ?? record.text,
            at: record.at,
            isOwn: false,
          );
  }

  KnownChat _known(DeliveryTarget target) {
    // Without the message it answered, which is no part of the address.
    final chat = DeliveryTarget(
      channel: target.channel,
      chatId: target.chatId,
      threadId: target.threadId,
    );
    final address = addressOf(chat);
    return knownChats(_kernel)
            .where((known) => known.address == address)
            .firstOrNull ??
        KnownChat(chat, chat.chatId);
  }

  static bool _isOf(SessionRecord session, String? agentId) =>
      agentId == null || session.agentId == agentId;

  /// Nobody knows who sent something without a conversation: a routine that
  /// tells of a problem, or the app itself.
  bool _isSentBy(Delivery delivery, String? agentId) =>
      switch (delivery.sessionId) {
        final id? => switch (_kernel.store.sessions.find(id)) {
          final session? => _isOf(session, agentId),
          null => false,
        },
        null => false,
      };
}
