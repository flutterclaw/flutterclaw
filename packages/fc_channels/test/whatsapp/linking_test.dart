import 'dart:async';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/core/local_channel_hub.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../core/support/bench.dart' show HastyRandom;
import 'support.dart';

const _other = WaAccount(
  id: WaChatId('34699999999@s.whatsapp.net'),
  number: '34699999999',
);

void main() {
  late TestRuntime phone;
  late FakeWhatsApp client;
  late LocalChannelHub hub;
  late ServiceClient http;

  /// What the opener of the client throws, as while the phone is locked.
  ChannelProblem? closed;

  /// Only the first one is attached: nothing here needs the runtime to know the
  /// next.
  Future<void> startHub({bool isFirst = false}) async {
    hub = LocalChannelHub(
      phone.runtime,
      kinds: [
        WhatsAppChannel(() async => closed == null ? client : throw closed!),
        const TelegramChannel(),
      ],
      http: http,
      random: HastyRandom(),
      partsWindow: const Duration(milliseconds: 5),
      patience: const Duration(milliseconds: 50),
    );
    if (isFirst) phone.runtime.attachChannels(hub);
    await hub.start();
  }

  setUp(() async {
    closed = null;
    phone = await TestRuntime.open(tearDown: addTearDown);
    client = FakeWhatsApp();
    http = ServiceClient();
    addTearDown(http.close);
    addTearDown(() => hub.close());
    await startHub(isFirst: true);
  });

  ChannelView view() => hub.channels.firstWhere((it) => it.id == 'whatsapp');
  JsonMap settings() => hub.settingsOf('whatsapp');
  Future<void> connected() => phone.until(() => hub.canSend('whatsapp'));

  Future<List<ChannelLinkStep>> linkAs(
    WaAccount account, {
    JsonMap settings = const {},
  }) async {
    final steps = hub
        .link(
          'whatsapp',
          const LinkByCode('+34 600 000 000'),
          settings: settings,
        )
        .toList();
    await client.linkAsked;
    client.finishLink(account);
    return steps;
  }

  Matcher refusedWith(ChannelFault fault) => isA<RuntimeRefusal>().having(
    (refusal) => ChannelFault.of(refusal)?.fault,
    'fault',
    fault,
  );

  test('shows a code, and connects when it was typed', () async {
    expect(view().isConfigured, isFalse);
    final steps = <ChannelLinkStep>[];
    final done = hub
        .link('whatsapp', const LinkByCode('+34 600 000 000'))
        .listen(steps.add)
        .asFuture<void>();
    final way = await client.linkAsked;
    expect((way as WaLinkByCode).number, ownNumber);
    client
      ..linkStep(const WaShowCode('ABCD2345'))
      ..linkStep(const WaLinking())
      ..finishLink();
    await done;

    expect((steps[0] as ShowLinkCode).code, 'ABCD2345');
    expect(steps[1], isA<LinkConfirming>());
    expect((steps[2] as ChannelLinked).accountName, '+$ownNumber');
    await connected();
    expect(view().isConfigured, isTrue);
    expect(view().accountName, '+$ownNumber');
    expect(settings(), {
      'account': ownNumber,
      'mode': 'self',
      'enabled': true,
      'dm_policy': 'allowlist',
      'owners': ['self', ownId],
      'read_receipts': true,
      'sign_answers': true,
    });
  });

  test('a number for the agent asks about people who write', () async {
    await linkAs(FakeWhatsApp.sample, settings: {'mode': 'number'});
    await connected();
    expect(settings()['mode'], 'number');
    expect(settings()['dm_policy'], 'ask');
    await client.receive('Hello', from: anaNumber, name: 'Ana');
    await phone.until(() => client.sent.isNotEmpty);
    expect(hub.requests.single.senderId, anaId);
    expect(client.sent.single.chat.value, anaId);
  });

  test('a number that cannot be one is refused before anything', () async {
    for (final number in ['', '600', '0034600000000', '1234567890123456']) {
      await expectLater(
        hub.link('whatsapp', LinkByCode(number)).drain<void>(),
        throwsA(refusedWith(ChannelFault.malformed)),
      );
    }
    expect(client.isLinking, isFalse);
  });

  test('says why it was not linked, and stores nothing', () async {
    final steps = hub.link('whatsapp', const LinkByQr()).toList();
    await client.linkAsked;
    client.failLink(const WaClosed(WaEnd.linkExpired));
    await expectLater(steps, throwsA(refusedWith(ChannelFault.linkExpired)));
    expect(settings(), isEmpty);
    expect(view().isConfigured, isFalse);
  });

  test('whoever leaves gives up', () async {
    final listening = hub.link('whatsapp', const LinkByQr()).listen(null);
    await client.linkAsked;
    await listening.cancel();
    await phone.until(() => !client.isLinking);
    expect(settings(), isEmpty);
  });

  test('a new attempt takes the place of the one before', () async {
    final first = hub.link('whatsapp', const LinkByQr()).toList();
    await client.linkAsked;
    final ended = expectLater(first, throwsA(isA<RuntimeRefusal>()));
    final second = hub.link('whatsapp', const LinkByCode(ownNumber)).toList();
    await ended;
    expect(await client.linkAsked, isA<WaLinkByCode>());
    client.finishLink();
    expect((await second).last, isA<ChannelLinked>());
  });

  test('linking again keeps who may write', () async {
    await linkAs(FakeWhatsApp.sample, settings: {'mode': 'number'});
    await connected();
    await hub.configure(
      'whatsapp',
      settings: {
        'dm_policy': 'allowlist',
        'allow_from': [anaId],
        'read_receipts': false,
      },
    );
    client.drop(const WaClosed(WaEnd.signedOut));
    await phone.until(() => view().fault == ChannelFault.linkEnded);
    await linkAs(FakeWhatsApp.sample);
    await connected();
    expect(settings()['mode'], 'number');
    expect(settings()['dm_policy'], 'allowlist');
    expect(settings()['allow_from'], [anaId]);
    expect(settings()['read_receipts'], isFalse);
  });

  test('another number begins with nobody', () async {
    await linkAs(FakeWhatsApp.sample, settings: {'mode': 'number'});
    await connected();
    await hub.configure(
      'whatsapp',
      settings: {
        'allow_from': [anaId],
        'groups': {
          familyId: {'enabled': true},
        },
      },
    );
    await linkAs(_other);
    await connected();
    expect(view().accountName, '+${_other.number}');
    expect(settings(), isNot(contains('allow_from')));
    expect(settings(), isNot(contains('groups')));
    expect(settings()['owners'], ['self', _other.id.value]);
  });

  test('an attempt that comes to nothing leaves the link that works', () async {
    await linkAs(FakeWhatsApp.sample);
    await connected();
    final steps = hub.link('whatsapp', const LinkByQr()).toList();
    await client.linkAsked;
    expect(client.isRunning, isFalse, reason: 'there is one connection');
    client.failLink(const WaClosed(WaEnd.linkExpired));
    await expectLater(steps, throwsA(refusedWith(ChannelFault.linkExpired)));
    await connected();
    expect(client.unlinks, 0);
    expect(view().accountName, '+$ownNumber');
  });

  test('removing it unlinks the phone, turning it off does not', () async {
    await linkAs(FakeWhatsApp.sample);
    await connected();
    await hub.setEnabled('whatsapp', enabled: false);
    expect(client.unlinks, 0);
    expect(client.isRunning, isFalse);

    await hub.configure(
      'whatsapp',
      settings: {for (final key in settings().keys) key: null},
    );
    expect(client.unlinks, 1);
    expect(client.account, isNull);
    expect(view().isConfigured, isFalse);
  });

  test('a phone that is locked cannot forget the link, and says so', () async {
    await linkAs(FakeWhatsApp.sample);
    await connected();
    await hub.close();
    closed = const ChannelProblem.needsOwner(
      'Unlock the phone.',
      fault: ChannelFault.phoneLocked,
    );
    await startHub();
    await phone.until(() => view().fault == ChannelFault.phoneLocked);
    await expectLater(
      hub.configure('whatsapp', settings: {'account': null}),
      throwsA(refusedWith(ChannelFault.phoneLocked)),
    );
    expect(view().isConfigured, isTrue);

    // It connects by itself once the phone was unlocked.
    await phone.until(() => view().fault == ChannelFault.phoneLocked);
    closed = null;
    phone.host.status = phone.host.status;
    await connected();
  });

  test('the owner hears once that the link has ended', () async {
    final notices = phone.host.notifier;
    await linkAs(FakeWhatsApp.sample);
    await connected();
    client.drop(const WaClosed(WaEnd.signedOut));
    await phone.until(() => notices.visible.isNotEmpty);
    expect(notices.visible.keys.single, 'channel-whatsapp');
    expect(notices.visible.values.single.title, 'WhatsApp has stopped');
    expect(view().state, 'needs_attention');

    // Nor again when the app starts anew.
    await hub.close();
    await startHub();
    await phone.until(() => view().fault == ChannelFault.linkEnded);
    expect(notices.history, hasLength(1));

    await linkAs(FakeWhatsApp.sample);
    await connected();
    expect(notices.visible, isEmpty);
  });

  test('a channel with a token is not linked', () async {
    await expectLater(
      hub.link('telegram', const LinkByQr()).drain<void>(),
      throwsA(isA<RuntimeRefusal>()),
    );
  });

  test('the link is held awake only while it is made', () async {
    final linking = linkAs(FakeWhatsApp.sample);
    await client.linkAsked;
    expect(phone.host.leases.held, isNotEmpty);
    await linking;
    await phone.until(() => phone.host.leases.held.isEmpty);
  });
}
