import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken, CancelledException;
import 'package:fc_daemon/fc_daemon.dart' show Remote, RemoteServer;
// ignore: implementation_imports
import 'package:fc_daemon/src/host/host_proxy.dart';
import 'package:fc_llm/fc_llm.dart' show PhoneModelReadiness;
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show FakeHostTools;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/app/services/own_recognition.dart'
    show OwnTranscriber;
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/host/kept_events.dart';
import 'package:flutterclaw/host/phone_host.dart';
import 'package:flutterclaw/host/secrets/phone_secrets.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNative phone;
  late FakeHostTools tools;
  late bool areToolsClosed;
  late Preferences preferences;

  Future<PhoneHost> start({
    bool isAndroid = true,
    NativeSystem? system,
    OwnTranscriber? own,
  }) => PhoneHost.create(
    native: system == null
        ? phone.native
        : Native(
            system: system,
            notices: phone.notices,
            lock: phone.lock,
            device: phone.device,
            posted: phone.posted,
            places: phone.places,
            papers: phone.papers,
            hearing: phone.hearing,
            ear: phone.ear,
            voice: phone.voice,
            line: phone.line,
            playing: phone.playing,
            speechFile: phone.speechFile,
            sandbox: phone.sandbox,
            screen: phone.screen,
            pill: phone.pill,
            intents: phone.intents,
            builtIn: phone.builtIn,
          ),
    tools: tools,
    closeTools: () async => areToolsClosed = true,
    preferences: preferences,
    spokenLanguage: () => 'ca-ES',
    ownTranscriber: own,
    isAndroid: isAndroid,
    secrets: PhoneSecrets(MemoryVault()),
    patience: const Duration(milliseconds: 20),
  );

  /// A new state, as the system reports it.
  void become({bool isForeground = true, int battery = 80, bool? isCharging}) {
    final last = phone.system.state;
    phone.system.emit(
      StatusChanged(
        status: phone.system.state = NativeStatus(
          batteryPercent: battery,
          isCharging: isCharging ?? last.isCharging,
          isLowPowerMode: last.isLowPowerMode,
          thermal: last.thermal,
          transport: last.transport,
          isOnline: last.isOnline,
          isProven: last.isProven,
          isMetered: last.isMetered,
          isConstrained: true,
          hasVpn: last.hasVpn,
          localAddresses: last.localAddresses,
          timeZone: last.timeZone,
          locale: last.locale,
          isForeground: isForeground,
        ),
      ),
    );
  }

  setUp(() {
    phone = FakeNative();
    tools = FakeHostTools();
    areToolsClosed = false;
    preferences = Preferences.inMemory();
  });

  test('TinyASR writes a recording down before the system is asked', () async {
    String? said = 'hola';
    final host = await start(own: (path, {language, cancel}) async => said);
    addTearDown(host.close);
    phone.hearing.hears = 'Hello.';
    preferences.hasMissedVoice.value = true;
    expect(await host.transcribe('/a', mimeType: 'audio/ogg'), 'hola');
    expect(phone.hearing.asked, isEmpty);
    expect(preferences.hasMissedVoice.value, isFalse);
    said = null;
    expect(await host.transcribe('/a', mimeType: 'audio/ogg'), 'Hello.');
  });

  test('a picture that the phone cannot copy is no error', () async {
    final host = await start();
    addTearDown(host.close);
    expect(await host.copyPicture('/a', maxSide: 9), isNull);
    phone.device.copiesPicture = (path, maxSize) =>
        throw const NativeException(NativeErrorCode.failed, 'Broken');
    expect(await host.copyPicture('/a', maxSide: 9), isNull);
    phone.device.copiesPicture = (path, maxSize) =>
        Uint8List.fromList([path.length, maxSize]);
    expect(await host.copyPicture('/a', maxSide: 9), [2, 9]);
  });

  group('from the isolate of the agent', () {
    late PhoneHost host;
    late RemoteServer<HostServices> server;
    late Remote<HostServices> remote;
    late HostProxy proxy;

    setUp(() async {
      host = await start();
      server = RemoteServer<HostServices>(host);
      remote = Remote<HostServices>(server.port);
      proxy = await HostProxy.connect(remote);
    });
    tearDown(() async {
      await proxy.close();
      remote.close();
      await server.close();
      await host.close();
    });

    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await proxy.secrets.read('nothing');
      }
    }

    test('the phone writes down a recording, or says that it cannot', () async {
      expect(await proxy.transcribe('/a', mimeType: 'audio/ogg'), isNull);
      expect(preferences.hasMissedVoice.value, isTrue);
      expect(phone.hearing.asked.last.language, 'ca-ES');
      phone.hearing.hears = 'Hello.';
      final said = await proxy.transcribe(
        '/a',
        mimeType: 'audio/ogg',
        language: 'de',
      );
      expect(said, 'Hello.');
      expect(phone.hearing.asked.last, (path: '/a', language: 'de'));
      expect(preferences.hasMissedVoice.value, isFalse);
    });

    test(
      'who gives up a recording does not keep the phone listening',
      () async {
        final cancel = CancelToken();
        phone.hearing.isSlow = true;
        final said = proxy.transcribe(
          '/long',
          mimeType: 'audio/ogg',
          cancel: cancel,
        );
        final gone = expectLater(said, throwsA(isA<CancelledException>()));
        await settle();
        expect(phone.hearing.asked.single.path, '/long');
        cancel.cancel();
        await gone;
        await settle();
        expect(phone.hearing.isListening, isFalse);
        // Nothing was missed: the owner did not want it any more.
        expect(preferences.hasMissedVoice.value, isFalse);
      },
    );

    test('the phone and its state are known', () async {
      expect(proxy.status.model, 'Pixel 9');
      expect(proxy.status.platform, 'android');
      expect(proxy.status.isMetered, isFalse);
      final seen = <int?>[];
      proxy.statusChanges.listen((s) => seen.add(s.batteryPercent));
      become(battery: 12);
      await settle();
      expect(seen, [12]);
      // Data Saver counts as a metered connection.
      expect(proxy.status.isMetered, isTrue);
      // On Wi-Fi it saves nothing.
      expect(proxy.status.isConstrained, isFalse);
    });

    test('a place that is reached arrives once it is stored', () async {
      const home = WatchedPlace(
        id: 'job',
        latitude: 52.5,
        longitude: 13.4,
        radius: 200,
      );
      await proxy.places.watch([home]);
      expect(phone.places.watched.single.id, 'job');
      expect(proxy.status.placeAccess, PlaceAccess.granted);

      final heard = <PlaceCrossing>[];
      proxy.places.crossings.listen(heard.add);
      await settle();
      phone.places.cross('job', isInside: true, at: DateTime.utc(2026, 5));
      await settle();
      expect(heard.single.placeId, 'job');
      expect(heard.single.isInside, isTrue);
      expect(heard.single.at, DateTime.utc(2026, 5));
      // The phone stays awake until it is on disk.
      expect(phone.system.leases, hasLength(1));
      expect(phone.places.confirmed, isEmpty);
      await proxy.places.confirm(heard.single.id);
      expect(phone.places.confirmed, [heard.single.id]);
    });

    test('the user can take the access to places back', () async {
      become(isForeground: false);
      phone.places.allowed = NativePlaceAccess.denied;
      become();
      await pumpEventQueue();
      await settle();
      expect(proxy.status.placeAccess, PlaceAccess.denied);
      phone.places.allowed = NativePlaceAccess.notDetermined;
      expect(await host.places.ask(), PlaceAccess.granted);
      expect(phone.places.questions, 1);
      await settle();
      expect(proxy.status.placeAccess, PlaceAccess.granted);
    });

    test('secrets are kept', () async {
      await proxy.secrets.write('a', 'b');
      expect(await host.secrets.read('a'), 'b');
    });

    test('commands run, and are there as soon as Linux is', () async {
      phone.sandbox
        ..state = FakeSandbox.statusOf(SandboxPhase.missing)
        ..onRun = (command) {
          phone.sandbox.emit(
            SandboxOutput(id: command.id, bytes: utf8.encode('one ')),
          );
          return FakeSandbox.result('one two');
        };
      phone.sandbox.emit(SandboxChanged(status: phone.sandbox.state));
      await settle();
      expect(proxy.shell!.isReady, isFalse);
      await host.linux.install();
      expect(host.linux.state.value, isA<LinuxReady>());
      await settle();
      expect(proxy.shell!.isReady, isTrue);
      final seen = StringBuffer();
      final result = await proxy.shell!.run(
        const ShellCommand(
          owner: ShellOwner.agent('main'),
          command: 'x',
          workspace: '/data/agents/main',
        ),
        cancel: CancelToken(),
        onOutput: (chunk) => seen.write(utf8.decode(chunk)),
      );
      expect(result.exitCode, 0);
      expect(seen.toString(), 'one two');
    });

    test('what the phone refuses is an error that travels', () async {
      phone.sandbox.state = FakeSandbox.statusOf(SandboxPhase.missing);
      await expectLater(
        proxy.shell!.run(
          const ShellCommand(owner: ShellOwner.agent('main'), command: 'x'),
          cancel: CancelToken(),
        ),
        throwsA(isA<Exception>()),
      );
    });

    test('a lease is held, lost and given back', () async {
      final lease = await proxy.leases.acquire(WorkKind.turn);
      expect(phone.system.leases, hasLength(1));
      phone.system.expire(phone.system.leases.keys.single);
      await lease.expired;
      expect(phone.system.leases, isEmpty);
      final next = await proxy.leases.acquire(WorkKind.turn);
      await next.release();
      await settle();
      expect(phone.system.leases, isEmpty);
    });

    for (final reason in [NativeWakeReason.alarm, NativeWakeReason.pulse]) {
      // The agents look at their routines and at their connections.
      test('a wake-up by ${reason.name} rings', () async {
        final at = DateTime.utc(2030);
        await proxy.wakes.schedule(at);
        expect(phone.system.wake, at);
        final rung = proxy.wakes.wakes.first;
        await settle();
        phone.system.emit(Woken(reason: reason));
        await rung;
      });
    }

    test('a notice is shown and taken back', () async {
      become(isForeground: false);
      proxy.notifier.show(
        const HostNotice(
          kind: NoticeKind.reply,
          id: 'reply:s',
          agentId: 'default',
          sessionId: 's',
          title: 'Molty',
          body: 'Done',
        ),
      );
      await settle();
      expect(phone.notices.shown.keys, ['reply:s']);
      proxy.notifier.dismiss('reply:s');
      await settle();
      expect(phone.notices.shown, isEmpty);
    });
  });

  test('work that goes on when the user leaves keeps a service', () async {
    final host = await start();
    host.availability = Availability.whenOpen;
    final lease = await host.leases.acquire(WorkKind.turn);
    expect(phone.system.service, isNull);
    become(isForeground: false);
    await pumpEventQueue();
    expect(phone.system.service, isNotNull);
    phone.system.stopServiceAs(NativeServiceStop.user);
    await lease.expired;
    await pumpEventQueue();
    expect(phone.system.leases, isEmpty);
    await host.close();
  });

  test(
    'that nobody is reached is told once, in however many processes',
    () async {
      phone.system.isServiceRefused = true;
      become(isForeground: false);
      var host = await start();
      host.availability = Availability.always;
      await pumpEventQueue();
      expect(phone.notices.shown.keys, ['app:unreachable']);
      // The user swipes it away. A routine then starts the app again and again.
      phone.notices.shown.clear();
      await host.close();
      host = await start();
      host.availability = Availability.always;
      await pumpEventQueue();
      expect(phone.notices.shown, isEmpty);

      // It works again, and the next time is news.
      phone.system.isServiceRefused = false;
      phone.system.emit(Woken(reason: NativeWakeReason.alarm));
      await pumpEventQueue();
      expect(phone.system.service, isNotNull);
      phone.system.isServiceRefused = true;
      phone.system.stopServiceAs(NativeServiceStop.system);
      phone.system.emit(Woken(reason: NativeWakeReason.alarm));
      await pumpEventQueue();
      expect(phone.notices.shown.keys, ['app:unreachable']);

      // It is not true any more as soon as the service runs.
      phone.system.isServiceRefused = false;
      phone.system.emit(Woken(reason: NativeWakeReason.alarm));
      await pumpEventQueue();
      expect(phone.notices.shown, isEmpty);
      await host.close();
    },
  );

  group('the country', () {
    Future<bool> isInChina({String locale = 'en-US', String? store}) async {
      phone.system.state = phone.system.state..locale = locale;
      phone.system.store = store;
      final host = await start(isAndroid: false);
      await pumpEventQueue();
      final isThere = host.status.isInMainlandChina;
      await host.close();
      return isThere;
    }

    test('is that of the language of the phone', () async {
      expect(await isInChina(locale: 'zh-Hans-CN'), isTrue);
      expect(await isInChina(locale: 'en-CN'), isTrue);
      expect(await isInChina(locale: 'zh-Hant-HK'), isFalse);
      expect(await isInChina(locale: 'de-DE-u-rg-cnzzzz'), isFalse);
      expect(await isInChina(locale: 'zh-Hans'), isFalse);
    });

    test('or that of the account of the app store', () async {
      expect(await isInChina(store: 'CHN'), isTrue);
      expect(await isInChina(store: 'DEU'), isFalse);
      expect(await isInChina(locale: 'zh-Hans-CN', store: 'USA'), isTrue);
    });
  });

  test(
    'the AI of the phone is known at the start, and looked at again when the '
    'user comes back',
    () async {
      phone.builtIn.now = BuiltInStatus(
        readiness: BuiltInReadiness.off,
        contextWindow: 4096,
        takesTools: true,
      );
      final host = await start(isAndroid: false);
      addTearDown(host.close);
      expect(host.phoneModel.state!.id, 'apple-intelligence');
      expect(host.phoneModel.state!.readiness, PhoneModelReadiness.off);
      become(isForeground: false);
      phone.builtIn.now = FakeBuiltIn.ready;
      final news = host.statusChanges.firstWhere(
        (_) => host.phoneModel.state!.readiness == PhoneModelReadiness.ready,
      );
      become();
      await news;
    },
  );

  test('an iPhone has a Linux like an Android phone', () async {
    final host = await start(isAndroid: false);
    await pumpEventQueue();
    expect(host.linux.state.value, isA<LinuxReady>());
    final result = await host.shell!.run(
      const ShellCommand(owner: ShellOwner.agent('main'), command: 'ls'),
      cancel: CancelToken(),
    );
    expect(result.exitCode, 0);
    await host.close();
  });

  test('an iPhone goes on behind other apps', () async {
    phone.system.phone = phone.system.phone..hasSandbox = false;
    final host = await start(isAndroid: false);
    host.availability = Availability.whenOpen;
    expect(host.shell, isNull);
    expect(host.linux.state.value, isA<LinuxUnsupported>());
    expect(host.status.platform, 'ios');
    // Work has a lease of its own there.
    await host.leases.acquire(WorkKind.turn);
    become(isForeground: false);
    await pumpEventQueue();
    expect(phone.system.service, isNull);
    become();
    host.availability = Availability.always;
    become(isForeground: false);
    await pumpEventQueue();
    expect(phone.system.service, isNotNull);
    expect(host.isServed.value, isTrue);
    phone.system.stopServiceAs(NativeServiceStop.system);
    await pumpEventQueue();
    expect(host.isServed.value, isFalse);
    phone.system.emit(Woken(reason: NativeWakeReason.pulse));
    await pumpEventQueue();
    expect(host.isServed.value, isTrue);
    await host.close();
  });

  test('an iPhone in low power mode goes on', () async {
    final host = await start(isAndroid: false);
    host.availability = Availability.always;
    phone.system.state.isLowPowerMode = true;
    become(isForeground: false, battery: 15);
    await pumpEventQueue();
    expect(host.status.isLowPowerMode, isTrue);
    expect(host.isServed.value, isTrue);
    await host.close();
  });

  test('an iPhone that may not go on says what to do', () async {
    final host = await start(isAndroid: false);
    phone.system.isServiceRefused = true;
    become(isForeground: false);
    host.availability = Availability.always;
    await pumpEventQueue();
    expect(phone.notices.shown.keys, ['app:unreachable']);
    expect(
      phone.notices.shown.values.single.body,
      allOf(startsWith('iOS '), contains('Open the app once')),
    );
    await host.close();
  });

  test('a phone that takes its time does not hold up the start', () async {
    final system = LateSystem(phone.system);
    final host = await start(system: system);
    expect(host.status.model, '');
    expect(host.shell, isNotNull);
    expect(host.shell!.isReady, isFalse);
    system.answer.complete();
    await host.statusChanges.firstWhere((status) => status.model.isNotEmpty);
    await pumpEventQueue();
    expect(host.status.batteryPercent, 80);
    expect(host.status.isForeground, isTrue);
    await host.close();
  });

  test('a phone that cannot tell is no reason to stop', () async {
    final system = LateSystem(phone.system)
      ..answer.completeError(
        const NativeException(NativeErrorCode.failed, 'No'),
      );
    final host = await start(system: system);
    expect(host.status.platform, 'android');
    await host.close();
  });

  test('closing ends everything, once', () async {
    final host = await start();
    await host.leases.acquire(WorkKind.turn);
    final closing = host.close();
    expect(identical(host.close(), closing), isTrue);
    await closing;
    expect(areToolsClosed, isTrue);
    expect(phone.system.leases, isEmpty);
    become();
    await expectLater(
      host.leases.acquire(WorkKind.turn),
      throwsA(isA<Exception>()),
    );
  });

  test('what others need of the system waits for them', () async {
    final host = await start();
    phone.system.emit(MemoryLow(isCritical: false));
    await pumpEventQueue();
    expect(await host.otherEvents.first, isA<MemoryLow>());
    await host.close();
  });

  test('kept events go to the first listener, the oldest go first', () async {
    final kept = KeptEvents<int>(capacity: 2)
      ..add(1)
      ..add(2)
      ..add(3);
    final first = <int>[];
    final second = <int>[];
    kept.stream.listen(first.add);
    await kept.listened;
    kept.stream.listen(second.add);
    kept.add(4);
    await pumpEventQueue();
    expect(first, [2, 3, 4]);
    expect(second, isNot(contains(2)));
    kept
      ..close()
      ..add(5);
  });
}

/// Answers its first questions late, or not at all.
final class LateSystem implements NativeSystem {
  LateSystem(this._system);

  final FakeSystem _system;
  final Completer<void> answer = Completer();

  @override
  Stream<SystemEvent> get events => _system.events;

  @override
  Future<NativeInfo> info() => answer.future.then((_) => _system.info());

  @override
  Future<String?> storeCountry() =>
      answer.future.then((_) => _system.storeCountry());

  @override
  Future<NativeStatus> status() => answer.future.then((_) => _system.status());

  @override
  Future<bool> isServiceRunning() =>
      answer.future.then((_) => _system.isServiceRunning());

  @override
  Future<bool> wasServiceStoppedByUser() =>
      answer.future.then((_) => _system.wasServiceStoppedByUser());

  @override
  Future<void> setServiceTriggers(NativeServiceTriggers triggers) =>
      _system.setServiceTriggers(triggers);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
