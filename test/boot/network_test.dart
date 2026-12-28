import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/nearby_machines.dart';
import 'package:flutterclaw/boot/life/reachability.dart';
import 'package:flutterclaw/boot/network/announcer.dart';
import 'package:flutterclaw/boot/network/nearby.dart';
import 'package:flutterclaw/host/phone_host.dart' show Availability;
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart';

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
      Availability of(Object? mode, {bool isAndroid = true, bool or = false}) =>
          availabilityOf(mode: mode, isAndroid: isAndroid, isExpected: or);
      expect(of('open', or: true), Availability.whenOpen);
      expect(of('always'), Availability.always);
      expect(of('charging'), Availability.whileCharging);
      expect(of('auto'), Availability.whenOpen);
      expect(of('auto', or: true), Availability.always);
      expect(of(null, or: true), Availability.always);
      // iOS does not let it.
      expect(of('always', isAndroid: false), Availability.whenOpen);
      expect(of('auto', isAndroid: false, or: true), Availability.whenOpen);
      expect(of('charging', isAndroid: false), Availability.whileCharging);
    });

    test('and the notification says what is connected', () async {
      final phone = FakeThisPhone(state: const PhoneStarting());
      phone.connections.status.value = const GatewayStatus();
      final modes = <Availability>[];
      final texts = <String>[];
      var stopped = 0;
      final words = lookupWords(const Locale('en'));
      final reachability = Reachability(
        phone,
        isAndroid: true,
        words: () => words,
        language: LiveValue(null),
        setAvailability: modes.add,
        setText: texts.add,
        onStopped: () => stopped++,
      )..start();
      addTearDown(reachability.close);
      // Whatever the system has started is left alone until that is known.
      expect(modes, isEmpty);
      await phone.channels.setEnabled('telegram', enabled: true);
      final channels = phone.channels.all.value;
      phone.channels.all.value = const [];
      phone.state.value = const PhoneReady();
      await pumpEventQueue();
      expect(modes.last, Availability.whenOpen);
      expect(texts.last, words.noticeServiceNoLinks);
      phone.connections
        ..status.value = reachable()
        ..online.value = {'a', 'b'};
      phone.channels.all.value = channels;
      await pumpEventQueue();
      expect(modes.last, Availability.always);
      expect(texts.last, contains(words.noticeServiceClients(2)));
      final connected = [
        for (final channel in channels)
          if (channel.state == 'connected') channel.name,
      ];
      expect(connected, isNotEmpty);
      expect(connected.every(texts.last.contains), isTrue);

      // They are gone for good, so nothing says that they are there.
      expect(stopped, 0);
      phone.state.value = const PhoneStarting();
      phone.state.value = const PhoneBroken('It has ended.');
      phone.connections.online.value = const {};
      await pumpEventQueue();
      expect(modes.last, Availability.whenOpen);
      expect(stopped, 1);
      phone.state.value = const PhoneReady();
      await pumpEventQueue();
      expect(modes.last, Availability.always);
    });

    for (final (isAndroid, times) in [(true, 1), (false, 0)]) {
      test('agents that never started are told on '
          '${isAndroid ? 'Android' : 'iOS: no'}', () async {
        final phone = FakeThisPhone(state: const PhoneStarting());
        var stopped = 0;
        final reachability = Reachability(
          phone,
          isAndroid: isAndroid,
          words: () => lookupWords(const Locale('en')),
          language: LiveValue(null),
          setAvailability: (_) {},
          setText: (_) {},
          onStopped: () => stopped++,
        )..start();
        addTearDown(reachability.close);
        phone.state.value = const PhoneBroken('The phone is locked.');
        await pumpEventQueue();
        expect(stopped, times);
      });
    }
  });
}
