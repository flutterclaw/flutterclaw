/// Lists of chats while the user changes them, and while they get longer.
library;

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/rig.dart';

const key = 'agent:main:main';

void main() {
  late Rig rig;

  JsonMap session(String key, {int at = 1000}) => {
    'key': key,
    'sessionId': 's-$key',
    'agentId': 'main',
    'displayName': key,
    'updatedAt': at,
  };

  setUp(() async {
    rig = Rig();
    rig.sessions[key] = session(key, at: 3000);
    await rig.signIn();
  });

  Future<void> loaded(bool Function() condition) async {
    await rig.until(condition);
    await settle();
  }

  group('show at once', () {
    const ref = ChatRef(machineId: 'm1', agentId: 'main', chatId: key);
    late ChatFeed feed;
    late List<bool> listed;
    ChatSummary? row() => feed.state.value.chats
        .where((chat) => chat.ref.chatId == key)
        .firstOrNull;

    setUp(() async {
      feed = rig.machine.chats(const ChatFilter());
      await loaded(() => !feed.state.value.isFromCache);
      await settle();
      listed = [];
      feed.state.changes.listen((_) => listed.add(row() != null));
    });

    test('that a chat was put away, and never bring it back', () async {
      final done = rig.machine.setArchived(ref, archived: true);
      expect(row(), isNull);
      await done;
      await settle();
      // The gateway of this test still lists it as it was.
      expect(row(), isNull);
      expect(listed, everyElement(isFalse));
    });

    test('that a chat was deleted', () async {
      final done = rig.machine.delete(ref);
      expect(row(), isNull);
      await done;
      await settle();
      expect(listed, everyElement(isFalse));
    });

    test('its pin, its name and that it is unread', () async {
      rig.gateway.methods['sessions.patch'] = (p, _) {
        final row = rig.sessions[key]!;
        rig.sessions[key] = {
          ...row,
          for (final name in ['pinned', 'unread', 'label'])
            if (p.containsKey(name)) name: p[name],
        };
        return {'ok': true};
      };
      final done = Future.wait([
        rig.machine.setPinned(ref, pinned: true),
        rig.machine.rename(ref, 'Garden'),
        rig.machine.setUnread(ref, unread: true),
      ]);
      expect(row()!.isPinned, isTrue);
      expect(row()!.title, 'Garden');
      expect(row()!.isUnread, isTrue);
      await done;
      expect(row()!.isPinned, isTrue);
      expect(row()!.title, 'Garden');
    });

    test('what the gateway refuses is taken back', () async {
      rig.gateway.methods['sessions.patch'] = (_, _) =>
          throw const Refusal('INVALID_REQUEST', 'no');
      final done = rig.machine.setArchived(ref, archived: true);
      expect(row(), isNull);
      await expectLater(done, throwsA(isA<Trouble>()));
      expect(row(), isNotNull);
    });
  });

  group('forgets what is gone elsewhere', () {
    ChatSummary row(String key, {int at = 1000, bool pinned = false}) =>
        ChatSummary(
          ref: ChatRef(machineId: 'm1', agentId: 'main', chatId: key),
          lastActiveAt: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
          isPinned: pinned,
        );

    Future<Iterable<String>> loadedOver(List<ChatSummary> remembered) async {
      rig.memory.saveChats('m1', remembered);
      final feed = rig.machine.chats(const ChatFilter());
      await loaded(() => !feed.state.value.isFromCache);
      feed.close();
      return rig.memory.known.keys.map((ref) => ref.chatId);
    }

    test('all that a whole list does not have', () async {
      final left = await loadedOver([row('gone'), row('old', at: 1)]);
      expect(left, [key]);
    });

    test('of a first page, only what it should have held', () async {
      rig.gateway.methods['sessions.list'] = (p, _) => {
        'sessions': [
          session(key, at: 3000),
          session('agent:main:cron:job', at: 2000),
        ],
        'hasMore': true,
        'nextOffset': 50,
      };
      final left = await loadedOver([
        row('gone', at: 2500),
        row('unpinned-and-gone', at: 10, pinned: true),
        row('further-down', at: 1500),
      ]);
      expect(left, unorderedEquals(['further-down', key]));
    });
  });

  test('goes on until something fits, past what routines did', () async {
    final asked = <int>[];
    rig.gateway.methods['sessions.list'] = (p, _) {
      final offset = p['offset'] as int? ?? 0;
      asked.add(offset);
      final page = offset ~/ 50;
      return {
        'sessions': [
          if (page == 3)
            session('agent:main:dashboard:old', at: 5)
          else if (page == 0)
            session(key)
          else
            session('agent:main:cron:job$page', at: 10),
        ],
        'hasMore': page < 4,
        if (page < 4) 'nextOffset': offset + 50,
      };
    };
    final feed = rig.machine.chats(const ChatFilter());
    await loaded(() => !feed.state.value.isFromCache);
    await settle();
    asked.clear();
    await feed.loadMore();
    expect(asked, [50, 100, 150]);
    expect(
      feed.state.value.chats.map((chat) => chat.ref.chatId),
      contains('agent:main:dashboard:old'),
    );
    expect(feed.state.value.hasMore, isTrue);
  });

  test('an open chat knows its row', () async {
    const ref = ChatRef(machineId: 'm1', agentId: 'main', chatId: key);
    final chat = rig.machine.openChat('main', key);
    addTearDown(chat.close);
    await rig.until(() => chat.details.value.summary != null);
    expect(chat.details.value.summary?.isArchived, isFalse);
    expect(chat.details.value.summary?.lastActiveAt, isNotNull);

    final done = rig.machine.setArchived(ref, archived: true);
    expect(chat.details.value.summary?.isArchived, isTrue);
    await done;
  });

  test('only a chat of its own proves which gateway this is', () async {
    ChatRef chat(String key) =>
        ChatRef(machineId: 'm1', agentId: 'main', chatId: key);
    const own = 'agent:main:dashboard:0f1e2d3c-1111-4222-8333-444455556666';
    const other = 'agent:main:dashboard:9f1e2d3c-1111-4222-8333-444455556666';
    rig.sessions[own] = session(own);
    expect(await rig.machine.hasAnyOf([chat(key)]), isNull);
    expect(await rig.machine.hasAnyOf([chat(other)]), isFalse);
    expect(await rig.machine.hasAnyOf([chat(other), chat(own)]), isTrue);
  });
}
