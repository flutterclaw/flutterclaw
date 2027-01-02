import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/shared/seen_places.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../discord/support.dart';

void main() {
  late RecordingLink link;

  setUp(() => link = RecordingLink());

  MessageReceived message(
    String id, {
    String chat = 'a',
    ChatKind kind = ChatKind.direct,
    bool isForUs = true,
  }) => MessageReceived(
    id: id,
    messageId: id,
    chat: ChatRef(id: chat, kind: kind),
    sender: const SenderRef(id: 'ana'),
    at: DateTime.utc(2027),
    text: 'x',
    isForUs: isForUs,
  );

  SeenPlaces places([Standing standing = Standing.letIn]) =>
      SeenPlaces(link, (_, _) => standing);

  /// The places a new process would ask about, with the last id of each.
  Future<List<(String, String)>> known({int most = 50}) async {
    final asked = <(String, String)>[];
    await places().missed(
      (place, _) async {
        asked.add((place.chat, place.last));
        return const [];
      },
      most: most,
      cancel: CancelToken.never,
    );
    return asked;
  }

  test('a place is read only up to where nothing is missing', () async {
    final seen = places();
    await seen.hand(message('8'));
    final slow = Completer<void>();
    link.onReceive = (event) => event.id == '9' ? slow.future : Future.value();
    final waiting = seen.hand(message('9'));
    await seen.hand(message('10'));
    expect(await known(), [('a', '8')]);
    slow.complete();
    await waiting;
    expect(await known(), [('a', '10')]);
  });

  test('what was not stored is not read', () async {
    final seen = places();
    link.onReceive = (_) => Future.error(StateError('full'));
    await expectLater(seen.hand(message('9')), throwsStateError);
    link.onReceive = null;
    await seen.hand(message('10'));
    expect(await known(), isEmpty);
  });

  test('direct chats come first, and the oldest are forgotten', () async {
    final seen = places();
    for (var i = 0; i < 25; i++) {
      await seen.hand(
        message(
          '1',
          chat: '$i',
          kind: i == 7 ? ChatKind.direct : ChatKind.group,
        ),
      );
    }
    expect(await known(), hasLength(20));
    expect((await known(most: 3)).map((it) => it.$1), ['7', '24', '23']);
  });

  test('the thread below a question is read from there on', () async {
    SeenPlaces slack() =>
        SeenPlaces(link, (_, _) => Standing.letIn, answersInThreads: true);
    await slack().hand(message('5', kind: ChatKind.group));
    await slack().hand(message('6', kind: ChatKind.group, isForUs: false));
    expect(await known(), [('a', '6'), ('a', '5')]);
  });

  test('chats of people who are ignored leave no trace', () async {
    await places(Standing.ignored).hand(message('1'));
    await places(Standing.asked).hand(message('2', isForUs: false));
    expect(link.storage, isEmpty);
  });
}
