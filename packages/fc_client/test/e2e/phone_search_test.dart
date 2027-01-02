/// The search of the app in the chats of the phone.
library;

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:test/test.dart';

import 'support/phone_rig.dart';

void main() {
  late PhoneRig rig;
  setUp(() async => rig = await PhoneRig.open());

  void chat(
    String id,
    List<String> texts, {
    String source = SessionSource.app,
    bool isArchived = false,
  }) {
    final kernel = kernelOf(rig.phone.runtime);
    kernel.store.sessions.create(
      NewSession(requestId: id, key: 'key-$id', source: source),
      id: id,
      agentId: 'default',
      workspace: '/w',
      principalId: 'owner',
      now: kernel.now,
    );
    for (final text in texts) {
      kernel.store.messages.append(
        id,
        MessageDraft(role: 'user', at: kernel.now, text: text),
      );
    }
    if (isArchived) kernel.store.sessions.update(id, {'archived': 1});
  }

  Future<ChatFeedState> search(
    String query, {
    bool archived = false,
    Set<ChatOrigin>? origins,
  }) async {
    final feed = rig.machine.chats(
      ChatFilter(query: query, archived: archived, origins: origins),
    );
    addTearDown(feed.close);
    await feed.refresh();
    return feed.state.value;
  }

  Set<String> ids(ChatFeedState state) => {
    for (final chat in state.chats) chat.ref.chatId,
  };

  test('runs of a routine do not hide a chat', () async {
    chat('mine', [
      'My flight to Madrid was moved, so I have to call the airline about the '
          'seats near the window.',
    ]);
    for (var run = 0; run < 110; run++) {
      chat('run$run', ['Rain in Madrid'], source: SessionSource.cron);
    }
    expect(ids(await search('Madrid')), {'mine'});
    final runs = await search('Madrid', origins: {ChatOrigin.routine});
    expect(runs.chats, hasLength(100));
  });

  test('one long chat does not hide the others', () async {
    for (var i = 0; i < 30; i++) {
      chat('c$i', [
        'Yesterday I met Maria at the station, she told me about flat $i.',
      ]);
    }
    chat('long', [for (var i = 0; i < 400; i++) 'Maria $i']);
    final found = await search('Maria');
    expect(found.chats, hasLength(31));
    expect([found.hasMore, found.isCut], [false, false]);
  });

  test('says when there may be more than it was given', () async {
    for (var i = 0; i < 110; i++) {
      chat('c$i', ['The word $i']);
    }
    final found = await search('word');
    expect(found.chats, hasLength(100));
    expect([found.hasMore, found.isCut], [false, true]);
  });

  test('archived chats do not hide open ones', () async {
    chat('mine', ['My flight to Madrid was moved to the next morning.']);
    for (var i = 0; i < 110; i++) {
      chat('old$i', ['Madrid'], isArchived: true);
    }
    expect(ids(await search('Madrid')), {'mine'});
    expect((await search('Madrid', archived: true)).chats, hasLength(100));
  });
}
