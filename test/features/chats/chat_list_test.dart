import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chats/chat_choice.dart';
import 'package:flutterclaw/features/chats/chat_list.dart';

import '../../support/app_harness.dart';

void main() {
  final now = DateTime(2026, 3, 18, 9, 41);

  ChatSummary chat(String id, DateTime? at, {bool isPinned = false}) =>
      ChatSummary(
        ref: ChatRef(machineId: 'phone', agentId: 'main', chatId: id),
        lastActiveAt: at,
        isPinned: isPinned,
      );

  test('days are those of the calendar', () {
    expect(spanOf(chat('a', now), now), DaySpan(DateTime(2026, 3, 18)));
    expect(
      spanOf(chat('a', DateTime(2026, 3, 18)), now),
      DaySpan(DateTime(2026, 3, 18)),
    );
    expect(
      spanOf(chat('a', DateTime(2026, 3, 17, 23, 59)), now),
      DaySpan(DateTime(2026, 3, 17)),
    );
    expect(
      spanOf(chat('a', DateTime(2026, 3, 16, 23, 59)), now),
      isA<LastDaysSpan>(),
    );
    expect(spanOf(chat('a', DateTime(2026, 3, 11)), now), isA<LastDaysSpan>());
    expect(
      spanOf(chat('a', DateTime(2026, 3, 10, 23, 59)), now),
      MonthSpan(DateTime(2026, 3)),
    );
    expect(spanOf(chat('a', null), now), isA<UndatedSpan>());
  });

  test('a time in the future is today, because clocks differ', () {
    expect(
      spanOf(chat('a', now.add(const Duration(hours: 30))), now),
      DaySpan(DateTime(2026, 3, 18)),
    );
  });

  test('each span has one header, pinned chats have their own', () {
    final lines = arrangeChats([
      chat('p', DateTime(2025), isPinned: true),
      chat('a', now),
      chat('b', now.subtract(const Duration(hours: 1))),
      chat('c', DateTime(2025, 12, 5)),
      chat('d', DateTime(2025, 12)),
    ], now);
    expect(
      [
        for (final line in lines)
          switch (line) {
            ChatHeader(:final span) => '${span.runtimeType}',
            ChatEntry(:final chat) => chat.ref.chatId,
          },
      ],
      ['PinnedSpan', 'p', 'DaySpan', 'a', 'b', 'MonthSpan', 'c', 'd'],
    );
    expect(arrangeChats(const [], now), isEmpty);
  });

  test('a chat that a machine lists several times is shown once', () {
    final lines = arrangeChats([
      chat('a', now),
      chat('b', now),
      chat('a', now),
      chat('a', DateTime(2025)),
    ], now);
    expect(
      [
        for (final line in lines)
          if (line case ChatEntry(:final chat)) chat.ref.chatId,
      ],
      ['a', 'b'],
    );
    expect(lines.whereType<ChatHeader>(), hasLength(1));
  });

  test('a choice asks only the machine of its agent', () {
    final app = TestApp()..fillWithSamples();
    final vera = app.studio.agents.all.value.first;
    final feed = ChatChoice(agent: vera).open(app.fleet, null);
    final chats = feed.state.value.chats;
    expect(chats, isNotEmpty);
    expect(
      chats.every(
        (chat) => chat.ref.machineId == 'studio' && chat.ref.agentId == vera.id,
      ),
      isTrue,
    );
    feed.close();
  });

  test('every way to start a chat belongs to exactly one filter', () {
    for (final origin in ChatOrigin.values) {
      expect(
        ChatSource.values.where((source) => source.origins.contains(origin)),
        hasLength(1),
      );
    }
  });
}
