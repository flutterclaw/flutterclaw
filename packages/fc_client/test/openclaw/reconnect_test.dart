/// What a machine must not keep believing after the connection was gone, and
/// chats that are named by the id they had before they existed.
library;

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart' show Refusal;
import 'support/fake_time.dart';
import 'support/rig.dart';

const key = 'agent:main:main';

void main() {
  late Rig rig;

  JsonMap session(String key, {bool running = false}) => {
    'key': key,
    'sessionId': 's-$key',
    'agentId': 'main',
    'displayName': key,
    'updatedAt': 3000,
    'hasActiveRun': running,
  };

  setUp(() async {
    rig = Rig();
    rig.sessions[key] = session(key);
    await rig.signIn();
  });

  Future<void> reconnect() async {
    final before = rig.gateway.peers.length;
    await rig.operator.close(1012);
    await rig.time.advance(const Duration(seconds: 5));
    await rig.until(
      () =>
          rig.gateway.peers.length > before && rig.machine.link.value is LinkUp,
      'reconnect',
    );
    await settle();
  }

  Future<void> writing() => rig.event('chat', {
    'runId': 'r1',
    'sessionKey': key,
    'seq': 1,
    'state': 'delta',
    'deltaText': 'Work',
  });

  test('a run whose end was missed does not keep the machine busy', () async {
    await writing();
    expect(rig.machine.isBusy, isTrue);
    final told = rig.busyChanges;
    await reconnect();
    await rig.until(() => !rig.machine.isBusy, 'the run is over');
    expect(rig.busyChanges, greaterThan(told));
  });

  test('a gateway that does not come back is not waited for', () async {
    await writing();
    expect(rig.machine.isBusy, isTrue);
    rig.gateway.onConnect = (_) => throw const Refusal('UNAVAILABLE', 'Later');
    await rig.operator.close(1012);
    await rig.time.advance(const Duration(minutes: 1));
    expect(rig.machine.isBusy, isTrue);
    await rig.time.advance(const Duration(minutes: 5));
    expect(rig.machine.isBusy, isFalse);
  });

  test('a run that goes on still counts after a reconnect', () async {
    await writing();
    rig.sessions[key] = session(key, running: true);
    await reconnect();
    await rig.until(() => rig.requests('sessions.describe').isNotEmpty);
    await settle();
    expect(rig.machine.isBusy, isTrue);
  });

  test('a chat is found by the id it had before it existed', () async {
    const temporary = ChatRef(
      machineId: 'm1',
      agentId: 'main',
      chatId: '${unbornPrefix}abc',
    );
    final chat = rig.machine.openChat('main', temporary.chatId);
    chat.send(const ChatMessage(text: 'hello'));
    await rig.until(() => rig.requests('chat.send').isNotEmpty, 'sent');
    await settle();
    final real = rig.outbox.refOf(temporary).value.chatId;
    expect(real, isNot(temporary.chatId));
    rig.sessions[real] = session(real);

    await rig.machine.rename(temporary, 'Garden');
    await rig.machine.setPinned(temporary, pinned: true);
    await rig.machine.setArchived(temporary, archived: true);
    await rig.machine.setUnread(temporary, unread: true);
    final export = await rig.machine.export(temporary);
    expect(rig.requests('chat.history').last['sessionKey'], real);
    expect(export.content, startsWith('# '));
    await rig.machine.delete(temporary);

    final patches = rig.requests('sessions.patch');
    expect(patches.map((p) => p['key']), everyElement(real));
    expect(patches, hasLength(4));
    expect(rig.requests('sessions.delete').single['key'], real);

    final again = rig.machine.openChat('main', temporary.chatId);
    expect(again, same(chat));
    expect(again.details.value.ref?.chatId, real);
  });
}
