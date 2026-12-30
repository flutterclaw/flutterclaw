import 'dart:math';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// The whole way of a reminder: the owner writes to their agent in a messenger,
/// the model calls the tool of the phone, time passes, and it comes.
///
/// Real are the runtime, the messengers and the tools of the phone. The model
/// follows a script, and the phone and the messenger are fakes.
void main() {
  const washing = {'title': 'sacar la ropa', 'in_minutes': 1};

  test('one in a minute comes to the chat once, and to the phone', () async {
    final way = await _Way.open();
    way.model
      ..calls('notify', washing)
      ..says('Listo, te aviso a las 10:01 por acá.');
    await way.says('podes mandarme un recordatorio en 1 minuto?');
    expect(way.texts.last, startsWith('Listo'));

    final told = way.resultOf('notify');
    expect(told, contains('"comes_at":"2027-01-04T10:01:00+01:00"'));
    expect(told, contains('a message in this chat on Telegram, and a notif'));
    expect(told, isNot(contains('on_iphone')));
    // The phone shows it by itself, whatever becomes of the app.
    final notice = way.phone.plannedNotices.kept.single;
    expect(notice.title, 'sacar la ropa');
    expect(notice.next, DateTime.utc(2027, 1, 4, 9, 1));
    // The app is woken for the message to the minute.
    expect(way.host.wakes.at, DateTime.utc(2027, 1, 4, 9, 1));

    final before = way.channel.sent.length;
    await way.pass(const Duration(seconds: 59));
    expect(way.channel.sent, hasLength(before));
    await way.pass(const Duration(seconds: 1));
    await way.until(() => way.channel.sent.length > before);
    expect(way.texts.last, 'Reminder: sacar la ropa');
    expect(way.channel.sent.last.target.chatId, 'me');
    final asked = way.model.requests.length;
    await way.pass(const Duration(hours: 1));
    expect(way.texts.where((text) => text.contains('ropa')), hasLength(1));
    expect(way.model.requests, hasLength(asked), reason: 'no model is asked');
    expect(way.runtime.cron.jobs(), isEmpty, reason: 'it is no routine');
  });

  test('a crash after it was sent does not send it again', () async {
    final way = await _Way.open();
    way.model
      ..calls('notify', washing)
      ..says('Listo.');
    await way.says('recordame');
    // It is stored before the agent confirms it.
    await way.crash();
    await way.pass(const Duration(minutes: 1));
    await way.until(() => way.texts.contains('Reminder: sacar la ropa'));
    way.model.says('De nada.');
    await way.says('gracias');
    await way.crash();
    await way.pass(const Duration(minutes: 1));
    expect(way.texts.where((text) => text.contains('ropa')), hasLength(1));
  });

  test('a messenger that is off keeps it until it is back', () async {
    final way = await _Way.open();
    way.model
      ..calls('notify', washing)
      ..says('Listo.');
    await way.says('recordame');
    await way.hub.setEnabled('telegram', enabled: false);
    await way.pass(const Duration(minutes: 1));
    expect(way.texts, isNot(contains('Reminder: sacar la ropa')));
    expect(way.phone.plannedNotices.kept, hasLength(1));
    await way.hub.setEnabled('telegram', enabled: true);
    await way.until(() => way.texts.contains('Reminder: sacar la ropa'));
  });

  test('is listed and cancelled in one, wherever it comes', () async {
    final way = await _Way.open();
    way.model
      ..calls('notify', washing)
      ..says('Listo.');
    await way.says('recordame');
    way.model
      ..calls('notify', const {'action': 'list'})
      ..says('Uno.');
    await way.says('cuales tengo?');
    expect(way.resultOf('notify'), contains('"also_in_chat_on":"Telegram"'));
    final id = way.phone.plannedNotices.kept.single.id;
    way.model
      ..calls('notify', {
        'action': 'cancel',
        'id': id,
        'title': 'sacar la ropa',
      })
      ..says('Cancelado.');
    await way.says('cancelalo');
    expect(way.phone.plannedNotices.kept, isEmpty);
    expect(way.runtime.cron.reminders(), isEmpty);
    await way.pass(const Duration(minutes: 2));
    expect(way.texts, isNot(contains('Reminder: sacar la ropa')));
  });

  test('comes to the chat where the phone may not show any', () async {
    final way = await _Way.open();
    way.phone.setPermission(PhoneAbility.notices, PermissionState.denied);
    way.model
      ..calls('notify', washing)
      ..says('Listo.');
    await way.says('recordame');
    final told = way.resultOf('notify');
    expect(told, contains('a message in this chat on Telegram only'));
    expect(told, contains('not_on_phone'));
    way.model
      ..calls('notify', const {'action': 'list'})
      ..says('Uno.');
    await way.says('cuales tengo?');
    expect(way.resultOf('notify'), contains('"only_in_chat_on":"Telegram"'));
    expect(way.resultOf('notify'), contains('2027-01-04T10:01:00+01:00'));
    await way.pass(const Duration(minutes: 1));
    await way.until(() => way.texts.contains('Reminder: sacar la ropa'));
  });

  test('on an iPhone the agent says what is certain', () async {
    final way = await _Way.open(platform: 'ios');
    way.model
      ..calls('notify', washing)
      ..says('Listo.');
    await way.says('recordame');
    expect(way.resultOf('notify'), contains('only while the app is open'));
  });

  test('a stranger gets none, and hears why', () async {
    final way = await _Way.open(
      rules: const {
        'dm_policy': 'open',
        'owners': ['me'],
      },
    );
    way.model
      ..calls('notify', washing)
      ..says('Solo para mi dueño.');
    await way.says('recordame', from: 'eve');
    expect(way.resultOf('notify'), contains('works only for your owner'));
    expect(way.prompt, contains('do it only for your owner'));
    expect(way.phone.plannedNotices.kept, isEmpty);
    await way.pass(const Duration(minutes: 2));
    expect(way.texts, ['Solo para mi dueño.']);
  });

  test('the owner nobody knows yet gets them once they said yes', () async {
    final way = await _Way.open(rules: const {'dm_policy': 'open'});
    way.model
      ..calls('notify', washing)
      ..says('Confirmá en la app que sos vos.');
    await way.says('recordame');
    expect(way.phone.plannedNotices.kept, isEmpty);
    expect(way.prompt, contains('answer the question whether this account is'));

    final asked = way.hub.requests.single;
    await way.hub.decide(asked.id, allow: true, isOwner: true);
    await way.until(() => way.texts.last.startsWith('Now I know'));
    way.model
      ..calls('notify', washing)
      ..says('Listo.');
    await way.says('y ahora?');
    expect(way.phone.plannedNotices.kept, hasLength(1));
    await way.pass(const Duration(minutes: 1));
    await way.until(() => way.texts.contains('Reminder: sacar la ropa'));
    expect(way.channel.sent.last.target.chatId, 'me');
  });
}

final class _Way {
  _Way._(this._test, this.phone, this._clock);

  /// Monday, January 4, 2027, 10:00 on the wall. Without [rules], the owner has
  /// said which account is theirs.
  static Future<_Way> open({
    String platform = 'android',
    JsonMap rules = const {
      'owners': ['me'],
    },
  }) async {
    final clock = ManualClock(DateTime.utc(2027, 1, 4, 9));
    final phone = FakePhone(isAndroid: platform == 'android', time: clock);
    final tools = PhoneTools(
      phone,
      tools: deviceTools(),
      clock: clock,
      zone: RuleZone.centralEurope(),
    );
    final host = FakeHost(
      tools: tools.tools,
      status: DeviceStatus(platform: platform, timeZone: 'Europe/Berlin'),
    );
    host.tools
      ..handler = tools.run
      ..describer = tools.describe;
    final test = await TestRuntime.open(
      tearDown: addTearDown,
      host: host,
      clock: clock,
    );
    addTearDown(() async {
      await tools.close();
      phone.dispose();
    });
    final way = _Way._(test, phone, clock);
    addTearDown(way._http.close);
    addTearDown(() => way.hub.close());
    way._attach();
    await way.hub.start();
    await way.hub.configure(
      way.channel.id,
      settings: rules,
      secrets: {'token': 'good'},
    );
    await way._isConnected();
    return way;
  }

  final TestRuntime _test;
  final FakePhone phone;
  final ManualClock _clock;
  final FakeChannel channel = FakeChannel();
  final ServiceClient _http = ServiceClient();
  late LocalChannelHub hub;

  ScriptedModel get model => _test.model;
  FakeHost get host => _test.host;
  ClawRuntime get runtime => _test.runtime;
  List<String> get texts => [for (final message in channel.sent) message.text];
  String get prompt => model.requests.last.system.context;

  void _attach() {
    hub = LocalChannelHub(
      runtime,
      kinds: [channel],
      http: _http,
      clock: _clock,
      random: Random(1),
      partsWindow: Duration.zero,
    );
    runtime.attachChannels(hub);
  }

  Future<void> _isConnected() async {
    await channel.connected;
    await until(() => hub.canSend(channel.id));
  }

  Future<void> until(bool Function() condition) =>
      _test.until(condition, limit: const Duration(seconds: 25));

  /// Says [text] and waits for the answer of the model.
  Future<void> says(String text, {String from = 'me'}) async {
    final before = channel.sent.length;
    await channel.receive(text, from: from, at: _clock.now());
    await until(() => channel.sent.length > before);
  }

  /// What the model read of its last call of [tool].
  String resultOf(String tool) => [
    for (final message in model.requests.last.messages)
      for (final part in message.parts)
        if (part is ToolResultPart && part.toolName == tool)
          for (final piece in part.parts)
            if (piece is TextPart) piece.text,
  ].last;

  /// Time passes, and the system wakes the app as it was asked to.
  Future<void> pass(Duration time) async {
    _clock.advance(time);
    host.wakes.wake();
    await pumpEventQueue(times: 50);
  }

  /// The process dies, and starts again.
  Future<void> crash() async {
    final old = hub;
    channel.cutOff();
    await _test.crash();
    await old.close();
    _attach();
    await hub.start();
    await _isConnected();
  }
}
