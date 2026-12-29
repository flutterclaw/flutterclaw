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
import 'package:flutterclaw/words/phone_formats.dart';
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

    group('and the notification', () {
      late FakeThisPhone phone;
      late List<Availability> modes;
      late List<NativeServiceUpkeep> upkeeps;
      String? details;
      late DateTime time;
      late LiveValue<bool> served;
      late List<String> texts;
      late List<bool> pauses;
      final words = lookupWords(const Locale('en'));

      Future<void> open({bool isAndroid = true}) async {
        modes = [];
        upkeeps = [];
        texts = [];
        details = null;
        pauses = [];
        final reachability = Reachability(
          phone,
          isAndroid: isAndroid,
          now: () => time,
          words: () => words,
          language: LiveValue(null),
          setAvailability: modes.add,
          setUpkeep: upkeeps.add,
          served: served,
          setText: (text, more) {
            texts.add(text);
            details = more;
          },
          setPaused: pauses.add,
        )..start();
        addTearDown(reachability.close);
      }

      setUp(() {
        time = DateTime(2026, 7, 14, 15);
        served = LiveValue(false);
        phone = FakeThisPhone(state: const PhoneStarting());
        phone.connections.status.value = const GatewayStatus();
      });

      test('says what is connected', () async {
        await open();
        // Whatever the system has started is left alone until that is known.
        expect(modes, isEmpty);
        await phone.channels.setEnabled('telegram', enabled: true);
        final channels = phone.channels.all.value;
        final accounts = phone.accounts.all.value;
        phone.channels.all.value = const [];
        phone.accounts.all.value = const [];
        phone.state.value = const PhoneReady();
        await pumpEventQueue();
        expect(modes.last, Availability.whenOpen);
        expect(texts.last, words.noticeServiceNoLinks);
        // An agent that can think is worth being reached.
        phone.accounts.all.value = accounts;
        await pumpEventQueue();
        expect(modes.last, Availability.always);
        phone.accounts.all.value = const [];
        await pumpEventQueue();
        expect(modes.last, Availability.whenOpen);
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
      });

      test('says more on Android when it is opened up', () async {
        await PhoneFormats.of('en', is24Hours: true);
        await open();
        phone.connections.status.value = const GatewayStatus();
        phone.state.value = const PhoneReady();
        await pumpEventQueue();
        expect(details, isNull);

        phone.connections.status.value = reachable();
        served.value = true;
        await pumpEventQueue();
        final lines = details!.split('\n');
        expect(lines, hasLength(3));
        expect(lines.first, texts.last);
        expect(lines[1], startsWith('In your network: http://'));
        expect(lines[2], startsWith('On since Jul 14, 3:00'));

        // Nothing in it moves with the clock.
        final before = details;
        time = DateTime(2026, 7, 16, 8);
        phone.channels.all.value = [...phone.channels.all.value];
        await pumpEventQueue();
        expect(details, before);

        served.value = false;
        await pumpEventQueue();
        expect(details, isNot(contains('On since')));
      });

      test('says on the lock screen of an iPhone what was last', () async {
        await PhoneFormats.of('en', is24Hours: false);
        await phone.channels.setEnabled('telegram', enabled: true);
        final telegram = phone.channels.all.value.firstWhere(
          (channel) => channel.id == 'telegram',
        );
        phone
          ..channels.all.value = [
            ChannelView(
              id: telegram.id,
              name: telegram.name,
              isConfigured: true,
              isEnabled: true,
              state: 'connected',
              lastActivityAt: DateTime(2026, 7, 14, 14, 2),
            ),
          ]
          ..state.value = const PhoneReady();
        await open(isAndroid: false);
        expect(modes.last, Availability.always);
        expect(
          texts.last,
          endsWith('\nLast activity: Telegram · 2:02\u202fPM'),
        );
        phone.channels.all.value = const [];
        await pumpEventQueue();
        expect(texts.last, words.noticeServiceNoLinks);
        await open();
        expect(texts.last, isNot(contains('\n')));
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
