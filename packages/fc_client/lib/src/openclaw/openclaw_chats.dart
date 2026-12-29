import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/chat.dart';
import '../api/chat_document.dart';
import '../api/trouble.dart';
import '../ports/outbox.dart';
import '../store/row_patch.dart';
import 'openclaw_core.dart';
import 'openclaw_sessions.dart';

/// Changes to chats as rows of a list.
final class OpenClawChats {
  OpenClawChats(this._core, this._sessions);

  final OpenClawCore _core;
  final OpenClawSessions _sessions;

  /// Only the phone knows a chat whose first message has not arrived.
  static bool _isUnborn(ChatRef chat) => chat.chatId.startsWith(unbornPrefix);

  Future<void> _change(
    ChatRef chat,
    RowPatch shown,
    Future<SessionPatch> Function() patch,
  ) async {
    if (_isUnborn(chat)) return;
    await _sessions.edit(chat.chatId, shown, () async {
      final change = await patch();
      await _core.ask((gateway) => gateway.sessions.patch(chat.chatId, change));
      return _sessions.describe(chat.chatId);
    });
  }

  Future<void> rename(ChatRef chat, String title) {
    final name = title.trim().isEmpty ? null : title.trim();
    return _change(
      chat,
      RowPatch(title: name),
      () async => SessionPatch(label: SetTo(name)),
    );
  }

  Future<void> setPinned(ChatRef chat, {required bool pinned}) => _change(
    chat,
    RowPatch(isPinned: pinned),
    () async => SessionPatch(isPinned: pinned),
  );

  Future<void> setArchived(ChatRef chat, {required bool archived}) =>
      _change(chat, RowPatch(isArchived: archived), () async {
        // The gateway wants to know which history is meant.
        final row = await _sessions.describe(chat.chatId);
        return SessionPatch(
          isArchived: archived,
          expectedSessionId: row?.sessionId,
        );
      });

  Future<void> setUnread(ChatRef chat, {required bool unread}) => _change(
    chat,
    RowPatch(isUnread: unread),
    () async => SessionPatch(isUnread: unread),
  );

  Future<void> delete(ChatRef chat) async {
    final outbox = _core.context.outbox;
    if (_isUnborn(chat)) {
      for (final message in [...outbox.of(chat).value]) {
        if (await outbox.takeBack(message.id) == null) {
          throw const Trouble(TroubleKind.busy, detail: 'Being sent');
        }
      }
    } else {
      await _sessions.edit(
        chat.chatId,
        const RowPatch(isDeleted: true),
        () async {
          await _core.ask((gateway) => gateway.sessions.delete(chat.chatId));
          _sessions.rows.remove(chat.chatId);
          return null;
        },
      );
    }
    _core.context.memory.forgetChat(chat);
  }

  /// The conversation as Markdown, [withWork] with the tools of the agent.
  Future<ChatExport> export(ChatRef chat, {bool withWork = false}) async {
    final row = await _sessions.describe(chat.chatId);
    final pages = <List<ChatMessage>>[];
    int? offset = 0;
    var count = 0;
    while (offset != null && count < _maxExported) {
      final history = ChatHistory.fromJson(
        await _core.ask(
          (gateway) => gateway.connection.request(
            'chat.history',
            params: {'sessionKey': chat.chatId, 'limit': 100, 'offset': offset},
            isIdempotent: true,
          ),
        ),
      );
      pages.add(history.messages);
      count += history.messages.length;
      offset = history.nextOffset;
      // Lets the screen draw between pages.
      await Future<void>.delayed(Duration.zero);
    }
    final title = row?.label ?? row?.title ?? 'Chat';
    final document = ChatDocument(
      title,
      withWork: withWork,
      model: pages.reversed
          .expand((page) => page)
          .map((m) => m.model)
          .nonNulls
          .lastOrNull,
    );
    if (offset != null) document.remark('Older messages are not included.');
    for (final message in pages.reversed.expand((page) => page)) {
      switch (message.role) {
        case ChatRole.user:
          document.said('You', message.text);
        case ChatRole.assistant:
          document.said('Agent', message.text);
          for (final part in message.parts) {
            if (part case ToolCallPart(:final name, :final arguments)) {
              document.used(name, arguments);
            }
          }
        case ChatRole.toolResult:
          document.answered(message.toolName, message.text);
        case ChatRole.system:
      }
    }
    return ChatExport(
      fileName: ChatExport.nameFor(title),
      content: document.toString(),
    );
  }

  static const _maxExported = 5000;
}
