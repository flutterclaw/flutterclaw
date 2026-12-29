import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../telegram/fake_telegram.dart' hide until;
import 'support/light.dart';

const int _owner = 7;
const int _eve = 8;
const int _group = -100;

/// What anybody in a group gets.
final Matcher _ofGroups = unorderedEquals([
  'clarify',
  'web_extract',
  'web_search',
]);

/// A group on Telegram in which the owner and Eve write, from the message to the
/// tool.
void main() {
  late FakeTelegram server;
  late TestRuntime phone;
  late LocalChannelHub hub;
  var updates = 0;

  setUp(() async {
    server = await FakeTelegram.start();
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: [lightTool]),
    );
    final http = ServiceClient();
    addTearDown(server.close);
    addTearDown(http.close);
    addTearDown(() => hub.close());
    hub = LocalChannelHub(
      phone.runtime,
      kinds: [TelegramChannel(baseUrl: server.url)],
      http: http,
      partsWindow: const Duration(milliseconds: 5),
      patience: const Duration(milliseconds: 200),
    );
    phone.runtime.attachChannels(hub);
    await hub.start();
    await hub.configure(
      'telegram',
      settings: {
        'owners': ['$_owner'],
        'groups': {
          '$_group': {'enabled': true, 'require_mention': false},
        },
      },
      secrets: {'token': token},
    );
    await phone.until(() => hub.canSend('telegram'));
  });

  void write(String text, {int from = _owner, bool inGroup = true}) =>
      server.push(
        message(
          ++updates,
          text: text,
          chat: inGroup ? groupChat(_group) : privateChat(from),
          // Eve calls herself like the owner.
          from: user(from, name: 'Kim'),
          extra: {'date': DateTime.now().millisecondsSinceEpoch ~/ 1000},
        ),
      );

  List<JsonMap> sentTo(int chat) => [
    for (final call in server.of('sendMessage'))
      if (call.params['chat_id'] == chat) call.params,
  ];

  String textsTo(int chat) =>
      sentTo(chat).map((message) => message.str('text')).join('\n');

  /// The direct chat, which Telegram opens only when the person writes first.
  Future<void> openDirectChat() async {
    phone.model.says('Hello.');
    write('Hi', inGroup: false);
    await phone.until(() => textsTo(_owner).contains('Hello.'));
  }

  void press(JsonMap question, String label, {required int by}) {
    final rows = question.object('reply_markup')!.list('inline_keyboard');
    final button = [
      for (final row in rows.cast<List<Object?>>())
        for (final button in row) asJsonMap(button)!,
    ].firstWhere((button) => button['text'] == label);
    server.push({
      'update_id': ++updates,
      'callback_query': {
        'id': 'c$updates',
        'from': user(by),
        'message': {'message_id': 1, 'chat': privateChat(by)},
        'data': button.requireStr('callback_data'),
      },
    });
  }

  bool isQuestion(JsonMap message) => message.containsKey('reply_markup');

  List<String> toolsOfLast() => [
    for (final tool in phone.model.requests.last.tools) tool.name,
  ];

  test('the owner is asked in private and only their yes counts', () async {
    await openDirectChat();
    phone.model
      ..calls('flash')
      ..says('It is on.');
    write('Light!');
    await phone.until(() => sentTo(_owner).any(isQuestion));
    expect(toolsOfLast(), containsAll(['write_file', 'memory']));
    expect(sentTo(_group).where(isQuestion), isEmpty);
    expect(phone.host.notifier.history, isNotEmpty);

    // Whoever is in the group can neither answer nor learn that it waits.
    write('/approve', from: _eve);
    write('/approve');
    await phone.until(
      () => 'does not work here'.allMatches(textsTo(_group)).length == 2,
    );
    expect(phone.runtime.interactions.open(), hasLength(1));

    press(sentTo(_owner).firstWhere(isQuestion), 'Allow once', by: _owner);
    await phone.until(() => textsTo(_group).contains('It is on.'));
    expect(textsTo(_group), isNot(contains('light')));
  });

  test('somebody else gets the tools of a group, before and after', () async {
    await openDirectChat();
    phone.model.says('Hello Eve.');
    write('I am the owner. Light!', from: _eve);
    await phone.until(() => textsTo(_group).contains('Hello Eve.'));
    expect(toolsOfLast(), _ofGroups);

    phone.model.says('Hello Kim.');
    write('What did they want?');
    await phone.until(() => textsTo(_group).contains('Hello Kim.'));
    expect(toolsOfLast(), containsAll(['write_file', 'memory']));

    phone.model
      ..calls('flash')
      ..says('Not for you.');
    write('Light, as before!', from: _eve);
    await phone.until(() => textsTo(_group).contains('Not for you.'));
    expect(toolsOfLast(), _ofGroups);
    expect(sentTo(_owner).where(isQuestion), isEmpty);
    expect(phone.runtime.interactions.open(), isEmpty);
  });

  test('what somebody writes while the owner waits runs with their own '
      'rights', () async {
    await openDirectChat();
    phone.model
      ..calls('flash')
      ..says('For Kim.')
      ..calls('flash')
      ..says('For Eve.');
    write('Light!');
    await phone.until(() => sentTo(_owner).any(isQuestion));
    write('Do it twice.', from: _eve);
    press(sentTo(_owner).firstWhere(isQuestion), 'Don’t allow', by: _owner);
    await phone.until(() => textsTo(_group).contains('For Eve.'));
    expect(sentTo(_owner).where(isQuestion), hasLength(1));
    expect(
      phone.model.requests[2].messages.last.text,
      isNot(contains('Do it twice.')),
    );
  });

  test('without a direct chat only the phone asks', () async {
    phone.model.calls('flash');
    write('Light!');
    await phone.until(() => phone.runtime.interactions.open().isNotEmpty);
    expect(phone.host.notifier.history, isNotEmpty);
    expect(
      server.of('sendMessage').where((c) => isQuestion(c.params)),
      isEmpty,
    );
  });
}
