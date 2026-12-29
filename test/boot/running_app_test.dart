import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show ManualClock;
import 'package:fc_native/fc_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';
import 'package:flutterclaw/boot/life/recovery.dart';
import 'package:flutterclaw/boot/window/app_window.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../local/support.dart' show obedientModel;
import 'support.dart';

/// The whole app but for its pages, with real agents.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('without a window the agents work, and one can come later', () async {
    final phone = AppPhone(llm: obedientModel);
    phone.native.system
      ..isUiAttached = false
      ..state.isForeground = false;
    await phone.open();
    expect(phone.windows, 0);
    final machine = phone.core.fleet.find(phoneMachineId)!;
    await until(machine.agents.all, (agents) => agents.isNotEmpty);
    phone.native.system.emit(UiAttached(isAttached: true));
    await eventually(() => phone.windows == 1);
    phone.native.system.emit(UiAttached(isAttached: true));
    await pumpEventQueue();
    expect(phone.windows, 1);
  });

  test('what could not open in the background opens for a window', () async {
    final phone = AppPhone(llm: obedientModel)..obstacle = Exception('Locked');
    phone.native.system
      ..isUiAttached = false
      ..state.isForeground = false;
    final app = await phone.open();
    expect(app.opening.value, isA<OpeningFailed>());
    expect(phone.windows, 0);
    phone.native.system.emit(UiAttached(isAttached: true));
    final opened = await until(app.opening, (state) => state is Opened);
    expect(opened, isA<Opened>());
    expect(phone.windows, 1);
  });

  test(
    'agents that could not start get another chance from the user',
    () async {
      final phone = AppPhone(isAndroid: false, llm: obedientModel);
      phone.vault.isLocked = true;
      phone.native.system
        ..isUiAttached = false
        ..state.isForeground = false;
      await phone.open(waitsForAgents: false);
      final state = phone.core.phone.state;
      expect(await until(state, (it) => it is PhoneBroken), isA<PhoneBroken>());
      phone.vault.isLocked = false;
      phone.change(isForeground: true);
      expect(await until(state, (it) => it is PhoneReady), isA<PhoneReady>());
    },
  );

  test('a window that comes while the opening fails is shown', () async {
    final phone = AppPhone(llm: obedientModel)..obstacle = Exception('Locked');
    final system = phone.native.system
      ..isUiAttached = false
      ..state.isForeground = false;
    phone.beforeObstacle = () => system.isUiAttached = true;
    final app = await phone.open();
    expect(phone.windows, 1);
    expect(await until(app.opening, (state) => state is Opened), isA<Opened>());
  });

  test('Siri gets an answer, and the chat stays', () async {
    final phone = AppPhone(isAndroid: false, llm: obedientModel)
      ..config = const {
        'model': {'default': 'fake/fake-model'},
      };
    final system = phone.native.system
      ..isUiAttached = false
      ..state.isForeground = false;
    final request = NativeRequest(
      id: 'r1',
      kind: NativeRequestKind.ask,
      text: 'How are you?',
      secondsLeft: 25,
    );
    // It came while the app was starting.
    system.emit(Requested(request: request));
    await phone.open();
    await eventually(() => system.answers.containsKey('r1'));
    expect(system.answers['r1'], (NativeRequestOutcome.done, 'ok'));
    final feed = phone.core.fleet.chats(const ChatFilter());
    addTearDown(feed.close);
    final state = await until(feed.state, (state) => state.chats.isNotEmpty);
    expect(state.chats, hasLength(1));
  });

  test('the chats of last time are there before the agents are', () async {
    final phone = AppPhone(llm: obedientModel)
      ..config = const {
        'model': {'default': 'fake/fake-model'},
      };
    await phone.open();
    final machine = phone.core.fleet.find(phoneMachineId)!;
    await until(machine.agents.all, (agents) => agents.isNotEmpty);
    final chat = machine.newChat(machine.agents.all.value.first.id)
      ..send(const ChatMessage(text: 'How are you?'));
    await until(chat.details, (it) => it.ref != null && !it.isRunning);
    chat.close();
    await phone.endProcess();

    // Without the keychain no agent can start.
    final slow = Completer<void>();
    phone.vault.delay = slow.future;
    final app = await phone.open(waitsForAgents: false);
    expect(app.opening.value, isA<Opened>());
    expect(phone.core.phone.state.value, isNot(isA<PhoneReady>()));
    final feed = phone.core.fleet.chats(const ChatFilter());
    addTearDown(feed.close);
    expect(feed.state.value.chats, hasLength(1));

    slow.complete();
    await until(phone.core.phone.state, (state) => state is PhoneReady);
  });

  test('says goodbye when nobody looks, and is there again after', () async {
    final phone = AppPhone(isAndroid: false, llm: obedientModel);
    await phone.open();
    final connections = phone.core.phone.connections;
    await connections.setReach(GatewayReach.loopback);
    bool listens(GatewayStatus status) =>
        status.ports.any((port) => port.isListening);
    final port = (await until(
      connections.status,
      listens,
    )).ports.firstWhere((port) => port.isListening).port;
    Future<bool> answers() async {
      try {
        (await Socket.connect('127.0.0.1', port)).destroy();
        return true;
      } on SocketException {
        return false;
      } on OSError {
        // It was closed while this was connecting.
        return false;
      }
    }

    expect(await answers(), isTrue);
    phone.change(isForeground: false);
    final leases = phone.native.system.leases;
    await eventually(() => leases.isNotEmpty);
    leases.keys.toList().forEach(phone.native.system.expire);
    for (var i = 0; i < 100 && await answers(); i++) {
      await pumpEventQueue();
    }
    expect(await answers(), isFalse);
    phone.change(isForeground: true);
    for (var i = 0; i < 100 && !await answers(); i++) {
      await pumpEventQueue();
    }
    expect(await answers(), isTrue);
  });

  test('a link that opened the app waits until the user is welcomed', () async {
    final phone = AppPhone(llm: obedientModel);
    phone.native.system.launch = NativeLaunch(
      kind: NativeLaunchKind.link,
      uri: 'flutterclaw:///inbox',
      files: const [],
    );
    final app = await phone.open();
    expect(app.navigator.place.covers, [const WelcomeCover()]);
    app.preferences.isWelcomed.value = true;
    await eventually(
      () => app.navigator.place.destination == Destination.inbox,
    );
  });

  test('a server that nobody looks at gets its agents back', () async {
    final clock = ManualClock();
    final phone = AppPhone(llm: obedientModel, clock: clock)
      ..config = const {
        'energy': {'mode': 'always'},
      };
    // The service starts the process, as after a restart of the phone.
    void boot() => phone.native.system
      ..service = NativeServiceNotice(
        title: '',
        text: '',
        stopLabel: '',
        usesMicrophone: false,
      )
      ..isUiAttached = false
      ..state.isForeground = false;
    boot();
    phone.vault.isLocked = true;
    await phone.open(waitsForAgents: false);
    final state = phone.core.phone.state;
    await until(state, (state) => state is PhoneBroken);
    await pumpEventQueue();
    final system = phone.native.system;
    expect(system.triggers, isNull, reason: 'What was armed stays armed');
    expect(system.service, isNotNull);
    expect(phone.native.notices.shown, hasLength(1));

    phone.vault.isLocked = false;
    clock.advance(Recovery.pauses.first);
    system.emit(Woken(reason: NativeWakeReason.pulse));
    expect(await until(state, (it) => it is PhoneReady), isA<PhoneReady>());
    await eventually(() => system.triggers?.onBoot ?? false);
    expect(system.service?.title, 'Your agents can be reached');
    expect(system.upkeep?.pulseMinutes, 10);
  });

  test('after three sudden ends the agents wait for the user', () async {
    final phone = AppPhone(llm: obedientModel);
    phone.paths.starts
      ..createSync(recursive: true)
      ..writeAsStringSync('{"unproven": 3}');
    await phone.open(waitsForAgents: false);
    final state = await until(
      phone.core.phone.state,
      (state) => state is PhoneBroken,
    );
    expect((state as PhoneBroken).detail, contains('3 times'));
    // Coming back is no decision.
    phone
      ..change(isForeground: false)
      ..change(isForeground: true);
    await pumpEventQueue();
    expect(phone.core.phone.state.value, isA<PhoneBroken>());
    await phone.core.phone.restart();
    expect(phone.core.phone.state.value, isA<PhoneReady>());
  });

  test('files that cannot be opened are no black window', () async {
    final phone = AppPhone(llm: obedientModel);
    // A directory cannot be a database.
    final blocked = Directory(phone.paths.lending)..createSync(recursive: true);
    await phone.open(waitsForAgents: false).onError((_, _) => phone.app!);
    expect(phone.app!.core, isNull);
    expect(phone.windows, 1);
    blocked.deleteSync();
  });

  test('the window is private when the user wants that', () async {
    final phone = AppPhone(llm: obedientModel);
    final app = await phone.open(waitsForAgents: false);
    app.preferences.privateScreen.value = true;
    await pumpEventQueue();
    expect(phone.native.system.isPrivate, isTrue);
  });

  test('notices of a chat go when the user opens it', () async {
    final phone = AppPhone(llm: obedientModel);
    final app = await phone.open(waitsForAgents: false);
    const chat = ChatRef(
      machineId: phoneMachineId,
      agentId: 'default',
      chatId: 'c1',
    );
    final notices = phone.native.notices;
    void leave() => notices.shown['old'] = NoticeSpec(
      id: 'old',
      topic: NoticeTopic.replies,
      title: '',
      body: '',
      hiddenText: '',
      threadId: '$chat',
      buttons: const [],
      payload: '',
      isSilent: false,
      atMillis: 0,
    );

    leave();
    app.navigator.go(Destination.chats, const [ChatSpot(chat)]);
    await pumpEventQueue();
    expect(notices.shown, isEmpty);
    // It is open, but nobody is reading.
    phone.change(isForeground: false);
    leave();
    await pumpEventQueue();
    expect(notices.shown, hasLength(1));
    phone.change(isForeground: true);
    await pumpEventQueue();
    expect(notices.shown, isEmpty);
    // The user stands in front of the locked app.
    app.preferences.isLocked.value = true;
    phone.native.lock
      ..way = NativeLockKind.touch
      ..away = const Duration(hours: 1);
    app.lock.left();
    await app.lock.returned();
    await pumpEventQueue();
    leave();
    phone.change(isForeground: false);
    phone.change(isForeground: true);
    await pumpEventQueue();
    expect(notices.shown, hasLength(1));
    await app.lock.unlock('It is you');
    await pumpEventQueue();
    expect(notices.shown, isEmpty);
  });
}
