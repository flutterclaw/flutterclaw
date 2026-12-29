import 'dart:async';
import 'dart:io';

import 'package:fc_native/fc_native.dart'
    show NativeStatus, NativeThermal, NativeTransport;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/host/server/host_report.dart';
import 'package:flutterclaw/host/server/phone_server_watch.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/app_harness.dart';

ChannelView _signal(String state, {bool isEnabled = true}) => ChannelView(
  id: 'signal',
  name: 'Signal',
  isConfigured: true,
  isEnabled: isEnabled,
  state: state,
);

NativeStatus _status({
  bool isOnline = true,
  bool? isCharging,
  int? battery,
  NativeThermal thermal = NativeThermal.nominal,
}) => NativeStatus(
  batteryPercent: battery,
  isCharging: isCharging,
  isLowPowerMode: false,
  thermal: thermal,
  transport: NativeTransport.wifi,
  isOnline: isOnline,
  isProven: isOnline,
  isMetered: false,
  isConstrained: false,
  hasVpn: false,
  localAddresses: const [],
  timeZone: 'Europe/Madrid',
  locale: 'en',
  isForeground: true,
);

void main() {
  late DateTime now;
  late LiveValue<List<ChannelView>> channels;
  late LiveValue<NativeStatus?> system;
  late StreamController<void> pulses;
  late PhoneServerWatch watch;
  late int starts;

  setUp(() {
    now = DateTime(2026, 3, 18, 1);
    starts = 0;
    channels = LiveValue([_signal('connecting')]);
    pulses = StreamController.broadcast(sync: true);
    system = LiveValue(null);
    watch = PhoneServerWatch(
      isServed: LiveValue(true),
      system: system,
      channels: channels,
      pulses: pulses.stream,
      start: () => starts++,
      now: () => now,
    );
  });
  tearDown(() async {
    await watch.close();
    await pulses.close();
  });

  Future<void> become(String state, {int after = 1, bool isEnabled = true}) {
    now = now.add(Duration(minutes: after));
    channels.value = [_signal(state, isEnabled: isEnabled)];
    return pumpEventQueue();
  }

  test('hands on that the owner wants it back', () {
    watch.start();
    expect(starts, 1);
  });

  test('follows network, charger and heat as the system tells', () async {
    expect(watch.condition.value, (
      isOnline: true,
      isCharging: true,
      battery: null,
      isHot: false,
    ), reason: 'nothing is wrong before the system has told');

    system.value = _status(isOnline: false, isCharging: false, battery: 40);
    await pumpEventQueue();
    expect(watch.condition.value, (
      isOnline: false,
      isCharging: false,
      battery: 40,
      isHot: false,
    ));

    system.value = _status(thermal: NativeThermal.serious);
    await pumpEventQueue();
    expect(watch.condition.value.isHot, isTrue);
    expect(watch.condition.value.isCharging, isTrue, reason: 'unknown');
  });

  group('the connection of a messenger', () {
    test('was gone only after it was there', () async {
      await become('reconnecting');
      expect(watch.gapsOf('signal'), isEmpty, reason: 'it never was there');
      await become('connected');
      await become('reconnecting', after: 60);
      final from = now;
      expect(watch.gapsOf('signal'), [(from: from, to: null)]);
      await become('needs_attention');
      await become('connected', after: 20);
      expect(watch.gapsOf('signal'), [(from: from, to: now)]);
    });

    test('is not missed when the owner pauses it', () async {
      await become('connected');
      await become('off', isEnabled: false);
      await become('connecting');
      expect(watch.gapsOf('signal'), isEmpty);
    });

    test('is forgotten after a day, and never fills the memory', () async {
      await become('connected');
      for (var i = 0; i < 300; i++) {
        await become('reconnecting');
        await become('connected');
      }
      expect(watch.gapsOf('signal'), hasLength(100));
      now = now.add(const Duration(days: 1, minutes: 1));
      expect(watch.gapsOf('signal'), isEmpty);
    });
  });

  test('remembers when the phone woke up last', () {
    expect(watch.lastPulseAt, isNull);
    pulses.add(null);
    expect(watch.lastPulseAt, now);
  });

  group('the gateway', () {
    late HttpServer server;
    var answer = '{"ok": true, "auth_required": true}';
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.write(request.uri.path == '/api/health' ? answer : '');
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));
    Uri at() => Uri.parse('http://127.0.0.1:${server.port}');

    test('answers at its address', () async {
      expect(await watch.answersAt(at()), isTrue);
    });

    test('is not whatever else took its port', () async {
      answer = '<html>Printer</html>';
      expect(await watch.answersAt(at()), isFalse);
    });

    test('is gone when nobody listens', () async {
      final gone = at();
      await server.close(force: true);
      expect(await watch.answersAt(gone), isFalse);
    });
  });

  test('an agent gets no name, number or address of the owner', () async {
    final phone = FakeThisPhone();
    phone.channels.all.value = [
      const ChannelView(
        id: 'signal',
        name: 'Signal',
        isConfigured: true,
        isEnabled: true,
        state: 'needs_attention',
        accountName: '+49 170 1234567',
        detail: 'Link the app again.',
        fault: ChannelFault.tokenRejected,
      ),
    ];
    final report = await makeHostReport(
      phone: phone,
      outside: FakeOutside()
        ..isFree = false
        ..service = ServiceRun(
          since: now,
          start: ServiceStart.phoneOn,
          outage: Outage(
            from: now.subtract(const Duration(hours: 5)),
            to: now,
            reason: OutageReason.phoneOff,
          ),
        ),
      server: FakeServerWatch(),
      notices: FakeNotices(),
      isAndroid: true,
    );
    expect(report.answers, 'always');
    expect(report.startedBy, 'the phone was turned on');
    expect(report.gone?.reason, 'the phone was off');
    expect(report.isHeldBack, isTrue);
    final signal = report.messengers.single;
    expect(signal.state, 'needs attention');
    expect(signal.problem, 'Link the app again.');
    expect([signal.name, signal.problem], everyElement(isNot(contains('+49'))));
  });

  test('an iPhone calls saving battery what its settings call it', () async {
    final phone = FakeThisPhone();
    phone.energy.value = const PhoneEnergy(
      EnergyLevel.saver,
      EnergyReason.lowPowerMode,
    );
    Future<List<String>> power({required bool isAndroid}) async =>
        (await makeHostReport(
          phone: phone,
          outside: FakeOutside(),
          server: FakeServerWatch(),
          notices: FakeNotices(),
          isAndroid: isAndroid,
        )).power;
    expect(await power(isAndroid: false), [startsWith('Low Power Mode')]);
    expect(await power(isAndroid: true), [startsWith('Battery saver')]);
  });

  test('what an agent of an iPhone hears about the background', () async {
    final phone = FakeThisPhone();
    final outside = FakeOutside();
    Future<String> answers(String mode, {required bool isHeld}) async {
      phone.settings['energy.mode'] = mode;
      outside.service = isHeld
          ? ServiceRun(since: now, start: ServiceStart.app)
          : null;
      final report = await makeHostReport(
        phone: phone,
        outside: outside,
        server: FakeServerWatch(),
        notices: FakeNotices(),
        isAndroid: false,
      );
      return report.answers;
    }

    expect(
      await answers('auto', isHeld: true),
      startsWith('always, until iOS'),
    );
    expect(await answers('auto', isHeld: false), contains('goes on when'));
    expect(await answers('charging', isHeld: true), contains('open the app'));
    expect(await answers('open', isHeld: false), startsWith('only while'));
  });
}
