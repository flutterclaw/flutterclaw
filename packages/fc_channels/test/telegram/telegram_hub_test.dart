import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'fake_telegram.dart';

void main() {
  late FakeTelegram server;
  late TestRuntime phone;
  late ServiceClient http;

  setUp(() async {
    server = await FakeTelegram.start();
    phone = await TestRuntime.open(tearDown: addTearDown);
    http = ServiceClient();
    addTearDown(http.close);
  });
  tearDown(() => server.close());

  Future<LocalChannelHub> attach() async {
    final hub = LocalChannelHub(
      phone.runtime,
      kinds: [TelegramChannel(baseUrl: server.url)],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
    );
    addTearDown(hub.close);
    phone.runtime.attachChannels(hub);
    await hub.start();
    return hub;
  }

  JsonMap now(int updateId, String text) => message(
    updateId,
    text: text,
    extra: {'date': DateTime.now().millisecondsSinceEpoch ~/ 1000},
  );

  test('a message is answered once, also across a restart', () async {
    phone.model.says('**Hello** there');
    final hub = await attach();
    await hub.configure(
      'telegram',
      settings: {
        'allow_from': ['7'],
      },
      secrets: {'token': token},
    );
    await until(() => server.of('getUpdates').isNotEmpty);
    server.push(now(1, 'hi'));
    await phone.until(() => server.of('sendMessage').isNotEmpty);
    final sent = server.of('sendMessage').single.params;
    expect(sent['text'], 'Hello there');
    expect(sent.objects('entities').single['type'], 'bold');
    await until(() => server.queue.isEmpty);

    // The server forgot nothing: it offers the update again.
    await phone.crash();
    await hub.close();
    server.queue.add(now(1, 'hi'));
    final polls = server.of('getUpdates').length;
    await attach();
    await until(() => server.of('getUpdates').length > polls + 1);
    expect(server.of('sendMessage'), hasLength(1));
    expect(phone.model.requests, hasLength(1));
  });

  test('a picture that is answered reaches the agent', () async {
    server.files['docs/big'] = [0xff, 0xd8, 0xff, 1];
    final hub = await attach();
    await hub.configure(
      'telegram',
      settings: {
        'allow_from': ['7'],
      },
      secrets: {'token': token},
    );
    await until(() => server.of('getUpdates').isNotEmpty);
    final question = now(1, 'What does this sign say?');
    question.object('message')!['reply_to_message'] = {
      'message_id': 55,
      'date': 1,
      'chat': privateChat(7),
      'from': user(999, isBot: true),
      'photo': [
        {'file_id': 'big', 'width': 900, 'height': 900, 'file_size': 4},
      ],
    };
    server.push(question);
    await phone.until(() => server.of('sendMessage').isNotEmpty);
    expect(server.of('getFile'), hasLength(1));
    expect(
      phone.model.requests.single.messages.last.text,
      contains('"photo.jpg" (image/jpeg'),
    );
  });

  test('a file that Telegram gives to no bot is named as such', () async {
    final hub = await attach();
    await hub.configure(
      'telegram',
      settings: {
        'allow_from': ['7'],
      },
      secrets: {'token': token},
    );
    await until(() => server.of('getUpdates').isNotEmpty);
    JsonMap document(int updateId, {int? size}) {
      final update = now(updateId, '');
      update.object('message')!
        ..remove('text')
        ..['document'] = {
          'file_id': 'big',
          'file_name': 'contract.pdf',
          'file_size': ?size,
        };
      return update;
    }

    String heard() => phone.model.requests.last.messages.last.text;
    const reason = 'larger than the 20 MB that Telegram gives to agents';

    server.push(document(1, size: 22 << 20));
    await phone.until(() => server.of('sendMessage').length == 1);
    expect(heard(), contains(reason));
    expect(server.of('getFile'), isEmpty);

    server
      ..answer('getFile', Answer.error(400, 'Bad Request: file is too big'))
      ..push(document(2));
    await phone.until(() => server.of('sendMessage').length == 2);
    expect(heard(), contains(reason));
    expect(server.of('getFile'), hasLength(1));
  });

  test('a link of the phone shows who the owner is, in private only', () async {
    final hub = await attach();
    await hub.configure('telegram', secrets: {'token': token});
    await until(() => server.of('getUpdates').isNotEmpty);
    List<String> chats() => [
      for (final call in server.of('sendMessage')) '${call.params['chat_id']}',
    ];

    // As the link https://t.me/claw_bot?startgroup=<code> would send it.
    final seen = hub.makeOwnerCode('telegram');
    server
      ..push(
        now(1, '/start@claw_bot $seen')
          ..object('message')!['chat'] = {'id': -100, 'type': 'supergroup'},
      )
      ..push(now(2, '/start $seen'));
    await phone.until(() => chats().isNotEmpty);
    expect(hub.settingsOf('telegram')['owners'], isNull);
    expect(hub.requests.map((it) => it.preview).toSet(), {'/start'});

    server.push(now(3, '/start ${hub.makeOwnerCode('telegram')}'));
    await phone.until(() => chats().length > 1);
    expect(chats(), ['7', '7']);
    expect(
      server.of('sendMessage').last.params['text'],
      startsWith('Now I know that it is you.'),
    );
    expect(hub.settingsOf('telegram')['owners'], ['7']);
    expect(phone.model.requests, isEmpty);
  });

  test('the optional switches can be set from the app', () async {
    final hub = await attach();
    server.answer('getWebhookInfo', Answer.ok({'url': 'https://x.test/h'}));
    await hub.configure(
      'telegram',
      settings: {'remove_webhook': 'yes', 'link_previews': true},
      secrets: {'token': token},
    );
    await until(() => server.of('deleteWebhook').isNotEmpty);
  });
}
