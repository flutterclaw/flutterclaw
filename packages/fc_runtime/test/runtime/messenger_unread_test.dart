import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Which answers in the chat of a messenger are something new in the app.
void main() {
  late TestRuntime phone;
  late FakeChannels channels;
  late String chat;

  const ana = Principal(id: 'whatsapp:ana', surface: Surface.directMessage);
  const ben = Principal(id: 'whatsapp:ben', surface: Surface.group);
  const toAna = DeliveryTarget(channel: 'whatsapp', chatId: 'ana');

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    channels = FakeChannels(id: 'whatsapp');
    phone.runtime.attachChannels(channels);
    chat = (await phone.newSession(source: 'whatsapp')).id;
  });

  bool isUnread() => phone.runtime.sessions.find(chat)!.isUnread;

  /// Whether the chats that the screens were told of last are unread.
  bool? told() => phone.events
      .whereType<SessionStateChanged>()
      .where((event) => event.sessionId == chat)
      .lastOrNull
      ?.session
      .isUnread;

  Future<void> until(bool Function() isSo) async {
    while (!isSo()) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> settled(DeliveryStatus status) => until(
    () =>
        phone.runtime.deliveries.open.isNotEmpty &&
        phone.runtime.deliveries.open.every(
          (delivery) => delivery.status == status,
        ),
  );

  Future<void> answer(Principal by, {DeliveryTarget? deliver = toAna}) async {
    phone.model.says('We are open.');
    await phone.ask('Are we open?', sessionId: chat, by: by, deliver: deliver);
  }

  Future<void> mark({required bool unread}) => phone.runtime.sessions.mutate(
    SessionMutation(
      sessionId: chat,
      requestId: 'mark ${phone.runtime.sessions.find(chat)!.revision}',
      change: ChangeListing(isUnread: unread),
    ),
    by: Principal.owner,
  );

  test('not those that went to the messenger', () async {
    for (final by in const [ana, ben]) {
      await answer(by);
      expect(isUnread(), isFalse, reason: by.id);
      await until(() => phone.runtime.deliveries.open.isEmpty);
      expect(isUnread(), isFalse, reason: by.id);
    }
  });

  test('those that somebody asked for in the app', () async {
    await answer(Principal.owner);
    expect(isUnread(), isTrue);
    // One more for the messenger does not read it for anybody.
    await answer(ana);
    expect(isUnread(), isTrue);
  });

  test('those that go nowhere else', () async {
    await answer(ana, deliver: null);
    expect(isUnread(), isTrue);
  });

  test('a mark by hand stays until somebody reads the chat', () async {
    await answer(ana);
    await mark(unread: true);
    await answer(ana);
    await until(() => phone.runtime.deliveries.open.isEmpty);
    expect(isUnread(), isTrue);
    await mark(unread: false);
    expect(isUnread(), isFalse);
  });

  test('taking messages back makes nothing new', () async {
    await answer(ana);
    await answer(ana);
    final last = phone.runtime.sessions
        .messages(chat, const MessageQuery())
        .messages
        .lastWhere((message) => message.role == 'user');
    final session = phone.runtime.sessions.find(chat)!;
    await phone.runtime.sessions.mutate(
      SessionMutation(
        sessionId: chat,
        requestId: 'undo',
        expectedRevision: session.revision,
        expectedGeneration: session.generation,
        change: RewindSession(last.id),
      ),
      by: Principal.owner,
    );
    expect(isUnread(), isFalse);
  });

  group('those that did not arrive', () {
    Future<void> refused() async {
      channels.onSend = (_, _) async => const SendRefused('Blocked');
      await answer(ana);
      await settled(DeliveryStatus.failed);
    }

    Future<void> sentAgain() async {
      channels.onSend = (_, _) async => const SendSucceeded(['1']);
      final open = phone.runtime.deliveries.open.toList();
      await phone.runtime.deliveries.retry(open.first.id);
      await until(
        () => phone.runtime.deliveries.open.length == open.length - 1,
      );
    }

    test('until they did', () async {
      await refused();
      expect(isUnread(), isTrue);
      await until(() => told() ?? false);
      await sentAgain();
      expect(isUnread(), isFalse);
      await until(() => !told()!);
    });

    test('until somebody has seen it', () async {
      await refused();
      await mark(unread: false);
      await mark(unread: true);
      await sentAgain();
      expect(isUnread(), isTrue, reason: 'it was marked by hand since');
    });

    test('until the last of them did', () async {
      await refused();
      await refused();
      await sentAgain();
      expect(isUnread(), isTrue);
      await sentAgain();
      expect(isUnread(), isFalse);
    });

    test('also when nobody knows', () async {
      channels.onSend = (_, _) async => const SendUncertain('No answer');
      await answer(ana);
      await settled(DeliveryStatus.unknown);
      expect(isUnread(), isTrue);
    });
  });
}
