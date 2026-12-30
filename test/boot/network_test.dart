import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/nearby_machines.dart';
import 'package:flutterclaw/boot/life/reachability.dart';
import 'package:flutterclaw/boot/network/announcer.dart';
import 'package:flutterclaw/boot/network/nearby.dart';
import 'package:flutterclaw/host/phone_host.dart' show Availability;
import 'package:flutterclaw/local/this_phone.dart';

import '../support/fake_this_phone.dart';

GatewayStatus reachable({
  GatewayReach reach = GatewayReach.network,
  bool isListening = true,
}) => GatewayStatus(
  reach: reach,
  ports: [
    const PortStatus(
      use: GatewayPort.hermes,
      port: 9119,
      addresses: ['192.168.1.20'],
    ),
    PortStatus(
      use: GatewayPort.openClaw,
      port: 18789,
      addresses: isListening ? const ['192.168.1.20'] : const [],
    ),
  ],
  networks: [
    LocalAddress(address: InternetAddress('192.168.1.20'), interface: 'wlan0'),
  ],
);

NativePeer peer(String name, {String host = '192.168.1.7'}) => NativePeer(
  type: '$openClawService.',
  name: name,
  host: host,
  port: 18789,
  txt: {'displayName': 'The $name'},
);

void main() {
  group('the phone is announced', () {
    test('only while somebody could reach it', () async {
      final system = FakeSystem();
      final status = LiveValue(const GatewayStatus());
      final announcer = Announcer(system, status: status, name: 'Pixel 9')
        ..start();
      await pumpEventQueue();
      expect(system.announcement, isNull);
      status.value = reachable();
      await pumpEventQueue();
      expect(system.announcement?.type, '_openclaw-gw._tcp');
      expect(system.announcement?.port, 18789);
      expect(system.announcement?.txt, {
        'role': 'gateway',
        'transport': 'gateway',
        'displayName': 'Pixel 9',
        'gatewayPort': '18789',
        'gatewayDirectReachable': '1',
      });
      for (final hidden in [
        reachable(reach: GatewayReach.loopback),
        reachable(isListening: false),
      ]) {
        status.value = hidden;
        await pumpEventQueue();
        expect(system.announcement, isNull);
        status.value = reachable();
        await pumpEventQueue();
        expect(system.announcement, isNotNull);
      }
      await announcer.close();
      expect(system.announcement, isNull);
    });

    test('under a name that fits', () {
      final long = announcementOf(reachable(), name: '🦞' * 60)!;
      expect(long.name.runes, hasLength(15));
      expect(long.txt['displayName']!.runes, hasLength(40));
    });
  });

  test('others are looked for while somebody wants to know', () async {
    final system = FakeSystem();
    final nearby = Nearby(system, isOwn: (peer) => peer.host == '192.168.1.20');
    system.events.listen(nearby.take);
    system.emit(PeerFound(peer: peer('early')));
    await pumpEventQueue();
    expect(nearby.found.value, isEmpty);

    final stop = nearby.look();
    final stopToo = nearby.look();
    expect(system.discovered, {openClawService});
    system
      ..emit(PeerFound(peer: peer('studio')))
      ..emit(PeerFound(peer: peer('attic', host: '192.168.1.8')))
      ..emit(PeerFound(peer: peer('self', host: '192.168.1.20')));
    await pumpEventQueue();
    expect(nearby.found.value, const [
      NearbyMachine(name: 'The attic', address: 'http://192.168.1.8:18789'),
      NearbyMachine(name: 'The studio', address: 'http://192.168.1.7:18789'),
    ]);
    system.emit(PeerLost(name: 'attic', type: openClawService));
    await pumpEventQueue();
    expect(nearby.found.value.single.name, 'The studio');
    stop();
    stop();
    expect(system.discovered, isNotEmpty);
    stopToo();
    await pumpEventQueue();
    expect(system.discovered, isEmpty);
    expect(nearby.found.value, isEmpty);
  });

  group('the phone can be reached', () {
    test('as the user wants it', () {
      Availability of(Object? mode, {bool or = false}) =>
          availabilityOf(mode: mode, isSetUp: or);
      expect(of('open', or: true), Availability.whenOpen);
      expect(of('always'), Availability.always);
      expect(of('charging'), Availability.whileCharging);
      expect(of('auto'), Availability.whenOpen);
      expect(of('auto', or: true), Availability.always);
      expect(of(null, or: true), Availability.always);
    });

    test('and stays awake as much as that is worth', () {
      (NativeHold, int) of(
        Object? reliability, {
        bool hasSocket = true,
        bool isSaving = false,
      }) {
        final upkeep = upkeepOf(
          reliability: reliability,
          hasSocket: hasSocket,
          isSaving: isSaving,
        );
        return (upkeep.hold, upkeep.pulseMinutes);
      }

      expect(of('auto'), (NativeHold.always, 10));
      expect(of(null), (NativeHold.always, 10));
      for (final less in [
        of('auto', hasSocket: false),
        of('auto', isSaving: true),
      ]) {
        expect(less, (NativeHold.whileCharging, 10));
      }
      expect(of('maximum', isSaving: true), (NativeHold.always, 15));
      expect(of('saving'), (NativeHold.never, 30));
    });

    group('and the service', () {
      late FakeThisPhone phone;
      late List<Availability> modes;
      late List<NativeServiceUpkeep> upkeeps;
      late List<bool> pauses;

      Future<void> open() async {
        modes = [];
        upkeeps = [];
        pauses = [];
        final reachability = Reachability(
          phone,
          setAvailability: modes.add,
          setUpkeep: upkeeps.add,
          setPaused: pauses.add,
        )..start();
        addTearDown(reachability.close);
      }

      setUp(() {
        phone = FakeThisPhone(state: const PhoneStarting());
        phone.connections.status.value = const GatewayStatus();
      });

      test('begins with an agent that can think, or a messenger', () async {
        await open();
        // Whatever the system has started is left alone until that is known.
        expect(modes, isEmpty);
        final accounts = phone.accounts.all.value;
        phone.channels.all.value = const [];
        phone.accounts.all.value = const [];
        phone.state.value = const PhoneReady();
        await pumpEventQueue();
        expect(modes.last, Availability.whenOpen);
        // An agent that can think is worth being reached.
        phone.accounts.all.value = accounts;
        await pumpEventQueue();
        expect(modes.last, Availability.always);
        phone.accounts.all.value = const [];
        await pumpEventQueue();
        expect(modes.last, Availability.whenOpen);
        phone.channels.all.value = const [
          ChannelView(
            id: 'telegram',
            name: 'Telegram',
            isConfigured: true,
            isEnabled: true,
            state: 'connected',
          ),
        ];
        await pumpEventQueue();
        expect(modes.last, Availability.always);
        phone.channels.all.value = const [];
        phone.connections.status.value = reachable();
        await pumpEventQueue();
        expect(modes.last, Availability.always);
      });

      test('stays while the agents are gone, and says so', () async {
        phone.state.value = const PhoneReady();
        await open();
        expect(modes, [Availability.always]);
        phone.state.value = const PhoneBroken('It has ended.');
        await pumpEventQueue();
        // Or nothing would bring them back while nobody looks.
        expect(modes, [Availability.always]);
        expect(pauses.last, isTrue);
        expect(upkeeps.last.hold, NativeHold.never);
        expect(upkeeps.last.pulseMinutes, isPositive);
        phone.state.value = const PhoneReady();
        await pumpEventQueue();
        expect(pauses.last, isFalse);
        expect(upkeeps.last.hold, isNot(NativeHold.never));
      });
    });
  });
}
