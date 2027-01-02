import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// The server of somebody who runs Signal at home, or something else that gives
/// [answers] by path.
Future<Uri> _serve(Map<String, Object?> answers) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) {
    final answer = answers[request.uri.path];
    // A receiving connection waits for messages, of which there are none.
    if (request.uri.path.startsWith('/v1/receive')) return;
    request.response
      ..statusCode = answer == null ? 404 : 200
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(answer ?? {'error': 'Not found'}));
    unawaited(request.response.close());
  });
  return Uri.parse('http://127.0.0.1:${server.port}');
}

const String _number = '+34600000000';

Future<Uri> _signal() => _serve({
  '/v1/about': {
    'mode': 'normal',
    'versions': ['v1', 'v2'],
    'version': '0.98',
  },
  '/v1/accounts': [_number],
});

/// Runs in the isolate of the agent. The owner there confirms the number of the
/// sample at once, and never another one.
Future<WhatsAppClient> _whatsApp(WhatsAppPlace place) async {
  final client = FakeWhatsApp();
  unawaited(_confirming(client));
  return client;
}

Future<void> _confirming(FakeWhatsApp client) async {
  while (!client.isClosed) {
    final way = await client.linkAsked;
    client.linkStep(const WaShowCode('ABCD1234'));
    if (way is WaLinkByCode &&
        way.number.endsWith(FakeWhatsApp.sample.number)) {
      client
        ..linkStep(const WaLinking())
        ..finishLink();
    } else {
      client.failLink(const WaClosed(WaEnd.linkExpired));
    }
  }
}

void main() {
  test('WhatsApp is linked step by step and unlinked', () async {
    final phone = TestPhone.empty()..whatsApp = _whatsApp;
    await phone.open();
    final channels = phone.now.channels;
    ChannelView whatsapp() => channels.all.value.first;
    expect(whatsapp().id, 'whatsapp');
    expect(channels.fieldsOf('whatsapp').map((field) => field.key), [
      'account',
      'mode',
      'read_receipts',
      'sign_answers',
    ]);

    await expectLater(
      channels.link('whatsapp', const LinkByCode('+4999999999')),
      emitsInOrder([
        isA<ShowLinkCode>(),
        emitsError(
          isA<Trouble>()
              .having((t) => t.kind, 'kind', TroubleKind.rejected)
              .having((t) => t.channelFault, 'fault', ChannelFault.linkExpired),
        ),
      ]),
    );
    expect(whatsapp().isConfigured, isFalse, reason: 'nothing is kept');

    final steps = await channels
        .link(
          'whatsapp',
          const LinkByCode('+34 600 000 000'),
          settings: const {'mode': 'self'},
        )
        .toList();
    expect(steps.map((step) => step.runtimeType), [
      ShowLinkCode,
      LinkConfirming,
      ChannelLinked,
    ]);
    expect((steps.first as ShowLinkCode).code, 'ABCD1234');
    expect(await channels.settingsOf('whatsapp'), containsPair('mode', 'self'));
    expect((whatsapp().isConfigured, whatsapp().isEnabled), (true, true));

    await channels.remove('whatsapp');
    expect(whatsapp().isConfigured, isFalse);
    expect(await channels.settingsOf('whatsapp'), isEmpty);
  });

  test('Signal is checked, connected and removed', () async {
    final test = await TestPhone.start();
    var channels = test.now.channels;
    ChannelView signal(Channels channels) =>
        channels.all.value.firstWhere((channel) => channel.id == 'signal');
    final address = await _signal();

    await expectLater(
      channels.save(
        'signal',
        settings: {'url': '$address', 'number': '+4999999999'},
      ),
      throwsA(
        isA<Trouble>()
            .having((t) => t.kind, 'kind', TroubleKind.rejected)
            .having(
              (t) => t.channelFault,
              'fault',
              ChannelFault.accountMissing,
            ),
      ),
    );
    expect(signal(channels).isConfigured, isFalse, reason: 'nothing is kept');

    final view = await channels.save(
      'signal',
      settings: {'url': '$address', 'number': _number},
      secrets: {'login': 'ana:top-secret'},
    );
    expect((view.isConfigured, view.isEnabled), (true, true));
    expect(signal(channels).isConfigured, isTrue);
    expect(
      '${await channels.settingsOf('signal')}',
      isNot(contains('top-secret')),
    );
    await channels.setEnabled('signal', enabled: false);
    expect(signal(channels).isEnabled, isFalse);

    // Two people have written.
    await test.now.there(_strangers);
    await test.reopen();
    channels = test.now.channels;
    expect(signal(channels).isConfigured, isTrue);
    expect(channels.requests.value.map((r) => r.senderName), ['Bea', 'Carl']);
    await channels.decide('1', allow: true);
    await channels.decide('2', allow: false);
    expect(channels.requests.value, isEmpty);
    expect(
      await channels.settingsOf('signal'),
      containsPair('allow_from', ['+341']),
    );

    await test.now.there(_strangers);
    await test.reopen();
    channels = test.now.channels;
    await channels.remove('signal');
    expect(signal(channels).isConfigured, isFalse);
    expect(signal(channels).accountName, isNull);
    expect(channels.requests.value, isEmpty);
    expect(await channels.settingsOf('signal'), isEmpty);
    expect(
      File('${test.root.path}/keychain').readAsStringSync(),
      isNot(contains('top-secret')),
    );
    await test.reopen();
    expect(signal(test.now.channels).isConfigured, isFalse);
    expect(test.now.channels.requests.value, isEmpty);
  });

  test('a messenger whose agent is deleted says so', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final agent = await phone.agents.create(const AgentDraft(name: 'Ada'));
    final address = await _signal();
    await phone.channels.save(
      'signal',
      settings: {'url': '$address', 'number': _number, 'agent': agent.id},
    );
    final change = next(
      phone.channels.all,
      (all) =>
          all.firstWhere((c) => c.id == 'signal').fault ==
          ChannelFault.agentMissing,
    );
    await phone.agents.delete(agent.id);
    await change;
  });

  test('a channel that somebody else changes', () async {
    final test = await TestPhone.start();
    final channels = test.now.channels;
    final change = next(
      channels.all,
      (all) => all.firstWhere((c) => c.id == 'slack').isEnabled,
    );
    await test.now.there(_enableSlack);
    await change;
  });

  test('skills are found and installed from the hub', () async {
    final hub = await _serve({
      '/api/v1/search': {
        'results': [
          {'slug': 'tides', 'ownerHandle': 'ana', 'displayName': 'Tides'},
        ],
      },
    });
    final test = await TestPhone.start(
      config: {
        'skills': {'hub_url': '$hub'},
      },
    );
    final agents = test.now.agents;
    final found = await agents.findSkills('moon');
    expect(found.single.reference, '@ana/tides');
    // It was taken down meanwhile.
    await expectLater(
      agents.installSkill(test.now.agent.id, found.single),
      throwsA(
        isA<Trouble>()
            .having((trouble) => trouble.kind, 'kind', TroubleKind.notFound)
            .having((trouble) => trouble.reason, 'reason', 'missing'),
      ),
    );
  });
}

Future<void> _enableSlack(LocalNode node) => node.runtime.config.patch({
  'channels': {
    'slack': {'enabled': true},
  },
});

/// As the channel notes them itself. It reads them when it starts.
void _strangers(LocalNode node) => node.runtime.storage.write(
  'channels.signal.requests',
  jsonEncode({
    'waiting': [
      for (final (id, sender, name) in [
        ('1', '+341', 'Bea'),
        ('2', '+342', 'Carl'),
      ])
        {
          'id': id,
          'sender': sender,
          'name': name,
          'code': 'ABCDEF',
          'group': false,
          'preview': 'Hi',
          'created_at': DateTime.now().millisecondsSinceEpoch - 1000,
          'chat': sender,
        },
    ],
  }),
);
