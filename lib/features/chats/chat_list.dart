import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

/// One line of a list of chats: a chat, or the header above some of them.
@immutable
sealed class ChatLine {
  const ChatLine();
}

final class ChatHeader extends ChatLine {
  const ChatHeader(this.span);

  final ChatSpan span;
}

final class ChatEntry extends ChatLine {
  const ChatEntry(this.chat);

  final ChatSummary chat;
}

/// When the chats below a header were used last.
@immutable
sealed class ChatSpan {
  const ChatSpan();
}

/// Those the user wants to keep in sight, whenever that was.
final class PinnedSpan extends ChatSpan {
  const PinnedSpan();
}

/// Today or yesterday.
final class DaySpan extends ChatSpan {
  const DaySpan(this.day);

  final DateTime day;

  @override
  bool operator ==(Object other) => other is DaySpan && other.day == day;

  @override
  int get hashCode => day.hashCode;
}

/// The days before yesterday, up to a week ago.
final class LastDaysSpan extends ChatSpan {
  const LastDaysSpan();
}

final class MonthSpan extends ChatSpan {
  const MonthSpan(this.month);

  /// Its first day.
  final DateTime month;

  @override
  bool operator ==(Object other) => other is MonthSpan && other.month == month;

  @override
  int get hashCode => month.hashCode;
}

/// Nobody knows when.
final class UndatedSpan extends ChatSpan {
  const UndatedSpan();
}

/// Puts headers between [chats], which are sorted: pinned ones first, then the
/// most recently active.
///
/// Rows are told apart by their chat, so one that a machine lists twice by
/// mistake is shown once. Otherwise the whole list would break.
List<ChatLine> arrangeChats(List<ChatSummary> chats, DateTime now) {
  final lines = <ChatLine>[];
  final seen = <ChatRef>{};
  ChatSpan? above;
  for (final chat in chats) {
    if (!seen.add(chat.ref)) continue;
    final span = spanOf(chat, now);
    if (span != above) lines.add(ChatHeader(span));
    above = span;
    lines.add(ChatEntry(chat));
  }
  return lines;
}

ChatSpan spanOf(ChatSummary chat, DateTime now) {
  if (chat.isPinned) return const PinnedSpan();
  final at = chat.lastActiveAt?.toLocal();
  if (at == null) return const UndatedSpan();
  // Days of the calendar, not of 24 hours, which differ when the clocks change.
  DateTime daysAgo(int days) => DateTime(now.year, now.month, now.day - days);
  if (!at.isBefore(daysAgo(0))) return DaySpan(daysAgo(0));
  if (!at.isBefore(daysAgo(1))) return DaySpan(daysAgo(1));
  if (!at.isBefore(daysAgo(7))) return const LastDaysSpan();
  return MonthSpan(DateTime(at.year, at.month));
}
