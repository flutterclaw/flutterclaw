import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/timeline.dart';
import '../../api/trouble.dart';
import '../../timeline/side_book.dart';
import '../../timeline/side_books.dart';
import '../line.dart';
import '../troubles.dart';
import 'command_line.dart';
import 'file_uploads.dart';

/// Questions and tasks beside a conversation: `/btw` and `/background`.
///
/// The server has methods of their own for them. It answers with an event, which
/// can come long after the request.
final class SideRequests {
  SideRequests(this._line, Clock clock) : _books = SideBooks(clock);

  /// How the server begins when it tells of a failure.
  static const String _failure = 'error:';

  final HermesLine _line;
  final SideBooks _books;

  /// What was asked beside the chat [chatId].
  SideBook of(String chatId) => _books.of(chatId);

  /// What the command [name] asks for. Null for all others.
  static SideKind? kindOf(String name) => switch (name.toLowerCase()) {
    'btw' => SideKind.question,
    'background' || 'bg' => SideKind.task,
    _ => null,
  };

  /// Whether [text] asks for something beside its chat.
  static bool isIn(String text) =>
      text.trimLeft().startsWith('/') &&
      kindOf(CommandLine.parse(text).name) != null;

  /// Hands [text] to the machine with [files], as they were uploaded, once.
  /// What becomes of it is told in the chat, so this never fails. [items] are
  /// those of the chat, if it is loaded.
  Future<void> ask(
    ChatRef chat,
    SideKind kind,
    String text, {
    List<JsonMap> files = const [],
    List<TimelineItem>? items,
  }) async {
    final book = _books.of(chat.chatId);
    final id = book.begin(kind, text, items: items);
    try {
      final prompts = _line.gateway.prompts;
      final (text: whole, :attachments) = FileUploads.partsOf(text, files);
      final name = await switch (kind) {
        SideKind.question => prompts.askAside(
          chat.chatId,
          whole,
          attachments: attachments,
        ),
        SideKind.task => prompts.runInBackground(
          chat.chatId,
          whole,
          attachments: attachments,
        ),
      };
      book.accepted(id, name, chat: _chatOf(chat, kind, name));
    } on RpcError catch (refusal) {
      book.ended(id, SideFailed(_line.troubleOf(refusal)));
    } on Object {
      // It may have arrived.
      book.ended(id, const SideLost());
    }
  }

  /// Shows that nobody knows what became of [text], which the app handed over
  /// before it ended.
  void lost(
    ChatRef chat,
    SideKind kind,
    String text, {
    List<TimelineItem>? items,
  }) {
    final book = _books.of(chat.chatId);
    book.ended(book.begin(kind, text, items: items), const SideLost());
  }

  /// Takes the end of something that was asked in [chat], here or elsewhere.
  void take(
    ChatRef chat,
    SideTaskCompleteEvent event, {
    List<TimelineItem>? items,
  }) {
    final kind = switch (event.kind) {
      SideTaskKind.aside => SideKind.question,
      SideTaskKind.background => SideKind.task,
      SideTaskKind.previewRestart => null,
    };
    if (kind == null) return;
    final text = event.isSilent ? '' : event.text.trim();
    _books
        .of(chat.chatId)
        .told(
          kind,
          event.taskId,
          text.startsWith(_failure)
              ? SideFailed(
                  Trouble(
                    TroubleKind.refusedByMachine,
                    detail: cleanDetail(text.substring(_failure.length)),
                  ),
                )
              : SideAnswered(text),
          ask: event.question,
          isSilent: event.isSilent,
          items: items,
          chat: _chatOf(chat, kind, event.taskId),
        );
  }

  /// A task is a chat of its own, which has the name of the task.
  static ChatRef? _chatOf(ChatRef chat, SideKind kind, String name) =>
      kind == SideKind.question
      ? null
      : ChatRef(machineId: chat.machineId, agentId: chat.agentId, chatId: name);

  void close() => _books.close();
}
