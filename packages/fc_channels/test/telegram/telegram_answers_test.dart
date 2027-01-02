import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../core/support/light.dart';
import 'fake_telegram.dart';

const _owner = 7;
const _friend = 8;

/// How an owner answers on Telegram without a word, as the service reports it.
void main() {
  late FakeTelegram server;
  late TestRuntime phone;
  var updates = 0;

  setUp(() async {
    server = await FakeTelegram.start();
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: [lightTool]),
    );
    final http = ServiceClient();
    final hub = LocalChannelHub(
      phone.runtime,
      kinds: [TelegramChannel(baseUrl: server.url)],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
      patience: const Duration(milliseconds: 200),
    );
    addTearDown(server.close);
    addTearDown(http.close);
    addTearDown(hub.close);
    phone.runtime.attachChannels(hub);
    await hub.start();
    await hub.configure(
      'telegram',
      settings: {
        'owners': ['$_owner'],
        'allow_from': ['$_friend'],
      },
      secrets: {'token': token},
    );
    await phone.until(() => hub.canSend('telegram'));
  });

  int now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// The question for the permission that the agent needs in [topic].
  Future<JsonMap> asked({int? topic}) async {
    phone.model
      ..calls('flash')
      ..says('It is on.');
    server.push(
      message(
        ++updates,
        text: 'Light!',
        extra: withoutNulls({
          'date': now(),
          'message_thread_id': topic,
          'is_topic_message': topic == null ? null : true,
        }),
      ),
    );
    bool isQuestion(JsonMap params) => params.containsKey('reply_markup');
    await phone.until(
      () => server.of('sendMessage').any((call) => isQuestion(call.params)),
    );
    return server
        .of('sendMessage')
        .map((call) => call.params)
        .firstWhere(isQuestion);
  }

  String valueIn(JsonMap question) => asJsonMap(
    (question.object('reply_markup')!.list('inline_keyboard').first!
            as List<Object?>)
        .first,
  )!.requireStr('callback_data');

  void tap(String value, {int by = _owner, JsonMap extra = const {}}) =>
      server.push({
        'update_id': ++updates,
        'callback_query': {
          'id': 'c$updates',
          'from': user(by),
          'chat_instance': '1',
          'data': value,
          ...extra,
        },
      });

  int calls() => phone.host.tools.calls.length;

  for (final topic in [null, 42]) {
    test('a tap without its message counts, topic $topic', () async {
      final question = await asked(topic: topic);
      expect(question['message_thread_id'], topic);
      tap(valueIn(question));
      await phone.until(() => calls() == 1);
    });
  }

  test('a tap without its message of somebody else does nothing', () async {
    final value = valueIn(await asked(topic: 42));
    tap(value, by: _friend);
    tap(value, extra: {'inline_message_id': 'i1'});
    await phone.until(() => server.of('answerCallbackQuery').length == 2);
    await pumpEventQueue();
    expect(calls(), 0);
    expect(phone.runtime.interactions.open(), hasLength(1));
  });

  test('a tap without its message on an old question is answered', () async {
    final value = valueIn(await asked(topic: 42));
    // As after a restart, when nobody knows the button any more.
    tap('${value}x');
    await phone.until(
      () => server
          .of('sendMessage')
          .any((call) => call.params['text'] == 'This question is closed.'),
    );
    expect(phone.runtime.interactions.open(), hasLength(1));
  });
}
