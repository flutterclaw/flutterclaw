import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/chat_document.dart';
import '../../api/trouble.dart';
import '../../ports/memory.dart';
import '../../ports/outbox.dart';
import '../../timeline/row_facts.dart';
import '../line.dart';
import 'chat_store.dart';

/// Renaming, pinning, archiving, marking, deleting and exporting a chat.
///
/// A change shows at once and is taken back when the server refuses it. It
/// goes over REST, which needs no subscription to the chat, and over the socket
/// on servers that lack it.
final class ChatActions {
  ChatActions({
    required this._line,
    required this._store,
    required this._outbox,
    required this._memory,
    required this._machineId,
  });

  final HermesLine _line;
  final ChatStore _store;
  final Outbox _outbox;
  final ClientMemory _memory;
  final String _machineId;

  Future<void> rename(ChatRef chat, String title) => _change(
    chat,
    RowPatch(title: title),
    rest: () => _line.api.sessions.edit(
      chat.chatId,
      profile: chat.agentId,
      title: title,
    ),
    socket: () => _line.gateway.sessions.changes.rename(
      chat.chatId,
      title,
      profile: chat.agentId,
    ),
  );

  Future<void> setPinned(ChatRef chat, {required bool pinned}) => _change(
    chat,
    RowPatch(isPinned: pinned),
    rest: () => _line.api.sessions.edit(
      chat.chatId,
      profile: chat.agentId,
      isPinned: pinned,
    ),
    socket: () => _line.gateway.sessions.changes.setFlags(
      chat.chatId,
      pinned: pinned,
      profile: chat.agentId,
    ),
  );

  Future<void> setArchived(ChatRef chat, {required bool archived}) => _change(
    chat,
    RowPatch(isArchived: archived),
    rest: () => _line.api.sessions.edit(
      chat.chatId,
      profile: chat.agentId,
      isArchived: archived,
    ),
    socket: () => _line.gateway.sessions.changes.archive(
      chat.chatId,
      archived: archived,
      profile: chat.agentId,
    ),
  );

  Future<void> setUnread(ChatRef chat, {required bool unread}) {
    // Marking a chat that is read as read, on every visit, is not worth a
    // request.
    if (_store.row(chat)?.isUnread == unread) return Future.value();
    return _change(
      chat,
      RowPatch(isUnread: unread),
      rest: () => _line.api.sessions.edit(
        chat.chatId,
        profile: chat.agentId,
        isUnread: unread,
      ),
      socket: () => _line.gateway.sessions.changes.setFlags(
        chat.chatId,
        unread: unread,
        profile: chat.agentId,
      ),
    );
  }

  Future<void> delete(ChatRef chat) async {
    if (_isUnborn(chat)) return _discard(chat);
    await _change(
      chat,
      const RowPatch(isDeleted: true),
      rest: () => _line.api.sessions.delete(chat.chatId, profile: chat.agentId),
      socket: () => _line.gateway.sessions.changes.delete(
        chat.chatId,
        profile: chat.agentId,
      ),
    );
    _memory.forgetChat(chat);
  }

  Future<ChatExport> export(ChatRef chat, {bool withWork = false}) async {
    final lease = _line.leases.hold(chat.chatId, profile: chat.agentId);
    try {
      return await _line.attempt(() async {
        await lease.snapshot;
        final file = await _line.gateway.sessions.export(
          chat.chatId,
          format: 'json',
        );
        return _readable(file.content, withWork: withWork) ??
            ChatExport(fileName: file.filename, content: file.content);
      });
    } finally {
      lease.release();
    }
  }

  /// Null for a file of another kind.
  static ChatExport? _readable(String json, {required bool withWork}) {
    final session = tryDecodeJsonObject(json);
    if (session == null || session['messages'] is! List) return null;
    final title = session.text('title') ?? 'Chat';
    final document = ChatDocument(
      title,
      withWork: withWork,
      model: session.text('model'),
    );
    final tools = <String, String>{};
    for (final row in session.objects('messages')) {
      final message = HermesMessage.fromJson(row);
      switch (message.part) {
        case RowRole.user || RowRole.steering:
          document.said('You', message.storedText);
        case RowRole.agent:
          document.said('Agent', message.storedText);
          for (final call in message.toolCalls) {
            tools[call.id] = call.name;
            document.used(call.name, call.arguments);
          }
        case RowRole.toolResult:
          document.answered(
            message.toolName ?? tools[message.toolCallId],
            message.text,
          );
        default:
      }
    }
    return ChatExport(
      fileName: ChatExport.nameFor(title),
      content: document.toString(),
    );
  }

  static bool _isUnborn(ChatRef chat) => chat.chatId.startsWith(unbornPrefix);

  /// A chat the server never heard of goes away with its messages, as far as
  /// they have not left.
  Future<void> _discard(ChatRef chat) async {
    for (final message in [..._outbox.of(chat).value]) {
      if (await _outbox.takeBack(message.id) == null) {
        throw const Trouble(
          TroubleKind.changed,
          detail: 'A message of this chat is already on its way',
        );
      }
    }
    _memory.saveDraft(chat, null);
  }

  Future<void> _change(
    ChatRef chat,
    RowPatch patch, {
    required Future<void> Function() rest,
    required Future<void> Function() socket,
  }) async {
    if (_isUnborn(chat)) {
      throw const Trouble(
        TroubleKind.unsupported,
        detail: 'The chat does not exist yet',
      );
    }
    _store.begin(chat, patch);
    var isAccepted = false;
    try {
      await _line.attempt(() async {
        try {
          await rest();
        } on HermesUnsupported {
          await socket();
        } on HermesApiError catch (error) {
          // Deleting what is gone has happened.
          if (!(patch.isDeleted && error.isNotFound)) rethrow;
        } on RpcError catch (error) {
          if (!(patch.isDeleted && error.reason == 'not_found')) rethrow;
        }
      });
      isAccepted = true;
    } finally {
      _store.settle(chat, patch, isAccepted: isAccepted);
      if (isAccepted && !patch.isDeleted) {
        final row = _store.base(chat);
        if (row != null) _memory.saveChats(_machineId, [row]);
      }
    }
  }
}
