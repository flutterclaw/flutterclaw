import 'dart:convert';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';

/// What a chat is called. One without a name goes by its first words.
String chatTitle(Words words, ChatSummary chat) => switch (chat) {
  ChatSummary(:final title?) when title.trim().isNotEmpty => title,
  ChatSummary(:final preview?) when preview.trim().isNotEmpty => preview,
  _ => words.appNewChat,
};

/// What can be done with a chat of a list, and only what its machine can do.
///
/// Lives in the page and not in a row, because an archived chat takes its row
/// with it before the user has read what happened.
final class ChatDeeds {
  const ChatDeeds(this._page, this._ref);

  /// The preference that says that a chat was archived here once.
  static const String hasArchived = 'chats.hasArchived';

  /// Of the page with the list.
  final BuildContext _page;
  final WidgetRef _ref;

  Machine? _machineOf(ChatSummary chat) =>
      _ref.read(fleetProvider).find(chat.ref.machineId);

  bool _can(ChatSummary chat, Ability ability) =>
      _machineOf(chat)?.info.value.can(ability) ?? false;

  /// Everything, for a long press and a right click.
  List<FcAction> menuOf(ChatSummary chat, {BuildContext? row}) => [
    ?_pin(chat),
    ?_unread(chat),
    ?_rename(chat, section: 1),
    ?_share(chat, row: row, section: 1),
    ?_archive(chat, section: 2),
    ?_delete(chat, section: 2),
  ];

  List<FcAction> swipesFromStart(ChatSummary chat) => [
    ?_unread(chat),
    ?_pin(chat),
  ];

  List<FcAction> swipesFromEnd(ChatSummary chat) => [
    ?_archive(chat),
    ?_delete(chat),
  ];

  FcAction? _pin(ChatSummary chat) {
    if (chat.isArchived || !_can(chat, Ability.pinChat)) return null;
    final words = _page.words;
    return FcAction(
      label: chat.isPinned ? words.chatsUnpin : words.chatsPin,
      icon: chat.isPinned ? FcIcon.unpin : FcIcon.pin,
      onSelected: () => attempt(
        _page,
        () async =>
            _machineOf(chat)?.setPinned(chat.ref, pinned: !chat.isPinned),
      ),
    );
  }

  FcAction? _unread(ChatSummary chat) {
    if (chat.isArchived || !_can(chat, Ability.markUnread)) return null;
    final words = _page.words;
    return FcAction(
      label: chat.isUnread ? words.chatsMarkRead : words.chatsMarkUnread,
      short: chat.isUnread ? words.chatsRead : words.chatsUnread,
      icon: chat.isUnread ? FcIcon.done : FcIcon.message,
      onSelected: () => attempt(
        _page,
        () async =>
            _machineOf(chat)?.setUnread(chat.ref, unread: !chat.isUnread),
      ),
    );
  }

  FcAction? _rename(ChatSummary chat, {required int section}) {
    if (!_can(chat, Ability.renameChat)) return null;
    return FcAction(
      label: _page.words.appRename,
      icon: FcIcon.edit,
      section: section,
      onSelected: () => rename(chat),
    );
  }

  Future<void> rename(ChatSummary chat) async {
    final words = _page.words;
    final title = await showFcPrompt(
      _page,
      title: words.chatsRenameTitle,
      confirm: words.appRename,
      initial: chat.title,
      hint: chatTitle(words, chat),
    );
    final name = title?.trim() ?? '';
    if (name.isEmpty || name == chat.title || !_page.mounted) return;
    await attempt(_page, () async => _machineOf(chat)?.rename(chat.ref, name));
  }

  FcAction? _share(
    ChatSummary chat, {
    required BuildContext? row,
    required int section,
  }) {
    if (!_can(chat, Ability.export)) return null;
    return FcAction(
      label: _page.words.appShare,
      icon: FcIcon.share,
      section: section,
      onSelected: () => attempt(_page, () async {
        final outside = _ref.read(outsideProvider);
        final export = await _machineOf(chat)?.export(chat.ref);
        // Nobody waits for it any more once they have left.
        if (export == null || !_page.mounted) return;
        await outside.share(
          files: [ExportedChat(chat.ref, export)],
          from: row != null && row.mounted ? row : null,
        );
      }),
    );
  }

  FcAction? _archive(ChatSummary chat, {int section = 0}) {
    if (!_can(chat, Ability.archiveChat)) return null;
    final words = _page.words;
    return FcAction(
      label: chat.isArchived ? words.chatsUnarchive : words.chatsArchive,
      icon: chat.isArchived ? FcIcon.unarchive : FcIcon.archive,
      section: section,
      onSelected: () => setArchived(chat, archived: !chat.isArchived),
    );
  }

  Future<void> setArchived(ChatSummary chat, {required bool archived}) async {
    // The notice with the way back can outlive the page.
    final machine = _machineOf(chat);
    if (machine == null) return;
    // From now on the list has to lead to the archive.
    final hasArchived = _ref
        .read(preferencesProvider)
        .flag(ChatDeeds.hasArchived, or: false);
    Future<bool> put({required bool archived}) =>
        attempt(_page, () => machine.setArchived(chat.ref, archived: archived));
    if (!await put(archived: archived)) return;
    if (archived) hasArchived.value = true;
    if (!_page.mounted) return;
    final words = _page.words;
    showFcNotice(
      _page,
      archived ? words.chatsArchivedDone : words.chatsUnarchivedDone,
      icon: archived ? FcIcon.archive : FcIcon.unarchive,
      action: words.appUndo,
      onAction: () => put(archived: !archived),
    );
  }

  FcAction? _delete(ChatSummary chat, {int section = 0}) {
    if (!_can(chat, Ability.deleteChat)) return null;
    return FcAction(
      label: _page.words.appDelete,
      icon: FcIcon.delete,
      destructive: true,
      section: section,
      onSelected: () => delete(chat),
    );
  }

  Future<void> delete(ChatSummary chat) async {
    final machine = _machineOf(chat);
    if (machine == null) return;
    final words = _page.words;
    final sure = await showFcConfirm(
      _page,
      title: words.chatsDeleteTitle(chatTitle(words, chat)),
      message: machine.kind == MachineKind.phone
          ? words.chatsDeleteTextHere
          : words.chatsDeleteText(machine.nameFor(words)),
      confirm: words.appDelete,
      destructive: true,
    );
    if (!sure || !_page.mounted) return;
    final navigator = AppNavigator.of(_page);
    if (!await attempt(_page, () => machine.delete(chat.ref))) return;
    // Next to the list, it would now show a chat that does not exist.
    final spot = ChatSpot(chat.ref);
    for (final destination in Destination.values) {
      final place = navigator.place;
      final depth = place.trailOf(destination).indexOf(spot);
      if (depth < 0) continue;
      navigator.place = place.closed(
        Standing.inDestination(destination, depth + 1),
      );
    }
  }
}

/// A chat as a file, to give it to another app.
final class ExportedChat extends ChatFile {
  ExportedChat(ChatRef chat, ChatExport export)
    : this._(chat, export, utf8.encode(export.content));

  ExportedChat._(ChatRef chat, ChatExport export, this._bytes)
    : super(
        // The same chat reads differently a message later.
        id: 'export ${chat.machineId} ${chat.chatId} ${_bytes.length}',
        name: export.fileName,
        mimeType: export.fileName.endsWith('.md')
            ? 'text/markdown'
            : 'text/plain',
        size: _bytes.length,
      );

  final List<int> _bytes;

  @override
  Stream<List<int>> open() => Stream.value(_bytes);
}
