/// WhatsApp from the app down to its client, through everything a phone does to
/// both: it sleeps, it changes its network, it is restarted, and the owner takes
/// the link away. Only the servers and the phone are played.
library;

import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart' show LocalNode, WhatsAppPlace;
import 'package:fc_native/fc_native.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../local/support.dart' show Agent, obedientModel;
import 'support.dart';

/// The client in the isolate of the agents. Nothing of the test reaches it but
/// through [AppPhone] and [_there].
FakeWhatsApp? _client;

Future<WhatsAppClient> _make(WhatsAppPlace place) async =>
    _client = FakeWhatsApp();

/// With the store that an earlier process left.
Future<WhatsAppClient> _makeLinked(WhatsAppPlace place) async =>
    _client = FakeWhatsApp(account: FakeWhatsApp.sample);

extension on AppPhone {
  Future<R> there<R>(FutureOr<R> Function(FakeWhatsApp client) ask) =>
      core.phone.there(_asking(ask));

  static FutureOr<R> Function(LocalNode) _asking<R>(
    FutureOr<R> Function(FakeWhatsApp) ask,
  ) =>
      (_) => ask(_client!);

  /// The client is made when it is first needed.
  static bool Function(LocalNode) _holds(bool Function(FakeWhatsApp) isTrue) =>
      (_) => switch (_client) {
        final client? => isTrue(client),
        null => false,
      };

  Future<void> eventuallyThere(
    bool Function(FakeWhatsApp client) isTrue,
  ) async {
    final limit = Stopwatch()..start();
    while (!await core.phone.there(_holds(isTrue))) {
      if (limit.elapsed > const Duration(seconds: 20)) fail('Not in time');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  ChannelView get whatsAppNow => core.phone.channels.all.value.firstWhere(
    (channel) => channel.id == 'whatsapp',
  );

  Future<void> whatsAppIs(String state) =>
      eventually(() => whatsAppNow.state == state);

  Future<void> link() async {
    final steps = core.phone.channels
        .link('whatsapp', const LinkByCode('+34 600 000 000'))
        .toList();
    await eventuallyThere((client) => client.isLinking);
    await there((client) => client.finishLink());
    expect((await steps).last, isA<ChannelLinked>());
    await whatsAppIs('connected');
  }
}

AppPhone _phone() =>
    AppPhone(llm: obedientModel, whatsApp: _make)
      ..config = const {
        'model': {'default': 'fake/fake-model'},
      };

int _checks(FakeWhatsApp client) => client.checks;
int _connections(FakeWhatsApp client) => client.connections;
int _answers(FakeWhatsApp client) => client.sent.length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a pulse or another network finds a dead connection, and the message '
      'is answered', () async {
    final phone = _phone();
    await phone.open();
    await phone.link();
    await eventually(() => phone.native.system.service != null);
    // A messenger that sends only to an open connection keeps the phone awake.
    expect(phone.native.system.upkeep?.hold, NativeHold.always);
    phone.change(isForeground: false);

    final checks = await phone.there(_checks);
    phone.native.system.emit(Woken(reason: NativeWakeReason.pulse));
    await phone.eventuallyThere((client) => client.checks > 0);
    expect(await phone.there(_checks), checks + 1);

    var connections = await phone.there(_connections);
    await phone.there((client) => client.isDead = true);
    phone.native.system.emit(Woken(reason: NativeWakeReason.pulse));
    await phone.eventuallyThere((client) => !client.isDead && client.isRunning);
    expect(await phone.there(_connections), ++connections);

    await phone.there((client) => client.isDead = true);
    phone.change(addresses: const ['192.168.1.77']);
    await phone.eventuallyThere((client) => !client.isDead && client.isRunning);
    expect(await phone.there(_connections), ++connections);

    await phone.there((client) => client.ownerWrites('Are you there?'));
    await phone.eventuallyThere((client) => client.sent.isNotEmpty);
    expect(await phone.there(_answers), 1);
  });

  test('a router that starts again gives the phone the same address, and it is '
      'connected again', () async {
    final phone = _phone();
    await phone.open();
    await phone.link();
    phone.change(isForeground: false);
    final connections = await phone.there(_connections);
    await phone.there((client) => client.isDead = true);
    phone.change(isOnline: false, addresses: const []);
    await eventually(() => !phone.core.host.system.value!.isOnline);
    phone.change(isOnline: true, addresses: const ['192.168.1.20']);
    await phone.eventuallyThere((client) => !client.isDead && client.isRunning);
    expect(await phone.there(_connections), connections + 1);
    await phone.there((client) => client.ownerWrites('Back again?'));
    await phone.eventuallyThere((client) => client.sent.isNotEmpty);
  });

  test('nothing holds the phone awake for it when it is off or its link is '
      'over', () async {
    final phone = _phone();
    await phone.open();
    await phone.link();
    final system = phone.native.system;
    await eventually(() => system.upkeep?.hold == NativeHold.always);
    final channels = phone.core.phone.channels;
    await channels.setEnabled('whatsapp', enabled: false);
    await eventually(() => system.upkeep?.hold == NativeHold.whileCharging);
    expect(await phone.there((client) => client.isRunning), isFalse);
    await eventually(() => system.leases.isEmpty);

    await channels.setEnabled('whatsapp', enabled: true);
    await eventually(() => system.upkeep?.hold == NativeHold.always);
    await phone.whatsAppIs('connected');
    await phone.there((client) => client.drop(const WaClosed(WaEnd.signedOut)));
    await phone.whatsAppIs('needs_attention');
    await eventually(() => system.upkeep?.hold == NativeHold.whileCharging);
    await eventually(() => system.leases.isEmpty);
  });

  test('stopped in its notification, it is started again on the page of the '
      'server', () async {
    final phone = _phone();
    await phone.open();
    await phone.link();
    final server = phone.core.services.server;
    await until(server.isServed, (isServed) => isServed);
    phone.native.system.stopServiceAs(NativeServiceStop.user);
    await until(server.isServed, (isServed) => !isServed);
    expect(phone.native.system.service, isNull);
    server.start();
    await until(server.isServed, (isServed) => isServed);
    expect(phone.native.system.service, isNotNull);
  });

  test('it is connected again after a restart, without the user', () async {
    final phone = _phone();
    await phone.open();
    await phone.link();
    await phone.kill();
    phone.whatsApp = _makeLinked;
    await phone.open();
    await phone.whatsAppIs('connected');
    expect(phone.native.system.upkeep?.hold, NativeHold.always);
    await phone.there((client) => client.ownerWrites('Still there?'));
    await phone.eventuallyThere((client) => client.sent.isNotEmpty);
  });

  test('a link that the owner removed is told once, and leads to linking '
      'again', () async {
    final phone = _phone();
    await phone.open();
    await phone.link();
    phone.change(isForeground: false);
    await eventually(() => !phone.core.host.system.value!.isForeground);
    await phone.there((client) => client.drop(const WaClosed(WaEnd.signedOut)));
    await phone.whatsAppIs('needs_attention');
    expect(phone.whatsAppNow.fault, ChannelFault.linkEnded);
    await eventually(() => phone.native.notices.shown.isNotEmpty);
    final notice = phone.native.notices.shown.values.single;
    expect(notice.title, 'WhatsApp has stopped');
    phone.core.preferences.isWelcomed.value = true;
    phone.native.notices.open(notice.id);
    await eventually(
      () => phone.app!.navigator.place.covers.contains(
        const SettingsCover([ChannelsSpot(), ChannelSpot('whatsapp')]),
      ),
    );
  });
}
