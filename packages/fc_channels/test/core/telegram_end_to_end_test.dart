import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../telegram/fake_telegram.dart' hide until;
import 'support/light.dart';

const int _owner = 7;
const int _stranger = 8;

/// Everything together: the runtime with a model that follows a script, the
/// hub, the Telegram adapter and a Bot API on this machine.
void main() {
  late FakeTelegram server;
  late TestRuntime phone;
  late ServiceClient http;
  late LocalChannelHub hub;
  var updates = 0;

  Future<void> until(bool Function() condition) =>
      phone.until(condition, limit: const Duration(seconds: 25));

  Future<void> attach({
    Duration partsWindow = const Duration(milliseconds: 5),
  }) async {
    hub = LocalChannelHub(
      phone.runtime,
      kinds: [TelegramChannel(baseUrl: server.url)],
      http: http,
      partsWindow: partsWindow,
      patience: const Duration(milliseconds: 200),
    );
    phone.runtime.attachChannels(hub);
    await hub.start();
  }

  setUp(() async {
    server = await FakeTelegram.start();
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: [lightTool]),
    );
    http = ServiceClient();
    addTearDown(server.close);
    addTearDown(http.close);
    addTearDown(() => hub.close());
    await attach();
    await hub.configure(
      'telegram',
      settings: {
        'owners': ['$_owner'],
      },
      secrets: {'token': token},
    );
    await until(() => hub.canSend('telegram'));
  });

  JsonMap write(String text, {int from = _owner}) => message(
    ++updates,
    text: text,
    chatId: from,
    extra: {'date': DateTime.now().millisecondsSinceEpoch ~/ 1000},
  );

  List<JsonMap> sentTo(int chat) => [
    for (final call in server.of('sendMessage'))
      if (call.params['chat_id'] == chat) call.params,
  ];
  List<String?> textsTo(int chat) => [
    for (final message in sentTo(chat)) message.str('text'),
  ];

  /// The button called [label] below [question].
  String buttonOf(JsonMap question, String label) => [
    for (final row
        in question
            .object('reply_markup')!
            .list('inline_keyboard')
            .cast<List<Object?>>())
      for (final button in row) asJsonMap(button)!,
  ].firstWhere((button) => button['text'] == label).requireStr('callback_data');

  void press(String value, {int from = _owner, int messageId = 1}) =>
      server.push({
        'update_id': ++updates,
        'callback_query': {
          'id': 'c$updates',
          'from': user(from),
          'message': {'message_id': messageId, 'chat': privateChat(from)},
          'data': value,
        },
      });

  bool isQuestion(JsonMap message) => message.containsKey('reply_markup');

  test('a command and a message are answered in order', () async {
    phone.model.says('It is **noon**.');
    server
      ..push(write('/help'))
      ..push(write('What time is it?'));
    await until(() => textsTo(_owner).length == 2);
    expect(textsTo(_owner).first, contains('/new'));
    expect(textsTo(_owner).last, 'It is noon.');
    expect(phone.model.requests, hasLength(1));
  });

  test('the parts of a long text become one prompt', () async {
    final before = hub;
    await phone.crash();
    await before.close();
    await attach(partsWindow: const Duration(milliseconds: 400));
    await until(() => hub.canSend('telegram'));
    for (final part in ['The first half', 'the second', 'and the end.']) {
      server.push(write(part));
      // Telegram hands over one part at a time.
      await until(() => server.queue.isEmpty);
    }
    await until(() => textsTo(_owner).isNotEmpty);
    expect(
      phone.model.requests.single.messages.last.text,
      endsWith('The first half\nthe second\nand the end.'),
    );
  });

  test('a stranger gets a code, and an answer once let in', () async {
    server.push(write('Hi', from: _stranger));
    await until(() => textsTo(_stranger).isNotEmpty);
    final request = hub.requests.single;
    expect(textsTo(_stranger).single, contains(request.code));
    expect(phone.model.requests, isEmpty);
    expect(server.of('sendChatAction'), isEmpty);
    await hub.decide(request.id, allow: true);
    await until(() => textsTo(_stranger).length == 2);
    server.push(write('Hi again', from: _stranger));
    await until(() => textsTo(_stranger).length == 3);
    expect(textsTo(_stranger).last, 'ok');
  });

  test('an approval survives a restart, and is used once', () async {
    phone.model.calls('flash');
    server.push(write('Light!'));
    await until(() => sentTo(_owner).any(isQuestion));
    final old = buttonOf(sentTo(_owner).firstWhere(isQuestion), 'Allow once');

    // The process ends while the owner thinks about it.
    final before = hub;
    await phone.crash();
    await before.close();
    phone.model.says('It is on.');
    await attach();
    await until(() => sentTo(_owner).where(isQuestion).length == 2);
    final fresh = buttonOf(sentTo(_owner).lastWhere(isQuestion), 'Allow once');
    expect(fresh, isNot(old));

    press(old);
    press(fresh, from: _stranger);
    await until(
      () => server
          .of('editMessageText')
          .any((call) => call.params['text'] == 'This question is closed.'),
    );
    expect(phone.host.tools.calls, isEmpty);

    press(fresh);
    press(fresh);
    await until(() => textsTo(_owner).contains('It is on.'));
    expect(phone.host.tools.calls, hasLength(1));
    await until(() => server.queue.isEmpty);
    expect(
      server.of('editMessageText').last.params['text'],
      endsWith('Allowed once.'),
    );
    expect(textsTo(_owner).where((text) => text == 'It is on.'), hasLength(1));
    expect(textsTo(_stranger), isEmpty);
  });
}
