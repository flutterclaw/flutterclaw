import '../api/chat.dart';

/// A change of a row that the server has not confirmed yet.
final class RowPatch {
  const RowPatch({
    this.title,
    this.isPinned,
    this.isArchived,
    this.isUnread,
    this.isDeleted = false,
  });

  final String? title;
  final bool? isPinned;
  final bool? isArchived;
  final bool? isUnread;
  final bool isDeleted;

  ChatSummary apply(ChatSummary row) => row.copyWith(
    title: title,
    isPinned: isPinned,
    isArchived: isArchived,
    isUnread: isUnread,
  );
}
