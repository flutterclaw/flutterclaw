/// Walks through `app.journey` without a phone: with the real pages, the real
/// agents and the real gateway. What the system of a phone would show is played
/// here, so a step that no longer fits is noticed before it costs half an hour on
/// the machines that have simulators.
library;

import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart' show WhatsAppFactory, linkedWhatsApp;
import 'package:fc_native/fc_native.dart' hide ScreenElement;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart'
    show
        PermissionState,
        PhoneAbility,
        PhoneApp,
        ScreenElement,
        ScreenView,
        SwitchState;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/boot/app_paths.dart';

import '../boot/model_server.dart';
import '../boot/support.dart';
import '../boot/user.dart';
import 'companion.dart';
import 'guests.dart';
import 'journey.dart';
import 'walker.dart';

/// The whole [journey] is one test, because its chapters build on each other.
/// [before] is for what is on the phone already. `main` begins with
/// [useRealTime]. A journey that comes to WhatsApp brings its own [whatsApp].
void walkThroughTheApp({
  required Set<String> traits,
  String journey = 'app',
  void Function(AppPaths paths, ModelServer model)? before,
  WhatsAppFactory whatsApp = linkedWhatsApp,
}) {
  final text = File('test/devices/$journey.journey').readAsStringSync();
  testWidgets('$journey.journey on ${traits.first}', (tester) async {
    final semantics = tester.ensureSemantics();
    final model = await ModelServer.start();
    addTearDown(model.close);
    final app = AppPhone(
      isAndroid: traits.contains('android'),
      whatsApp: whatsApp,
    );
    before?.call(app.paths, model);
    final phone = _Phone(tester, app, model);
    final problems = <String>[];
    // Like the drivers: what fails ends its chapter, and the next one goes on.
    for (final chapter in readJourney(text, traits: traits)) {
      for (final step in chapter.steps) {
        try {
          if (!await phone.take(step)) break;
        } on Object catch (problem) {
          problems.add(
            '${chapter.name}, $step\n'
            '${problem is TestFailure ? problem.message : problem}',
          );
          break;
        }
      }
    }
    expect(problems.join('\n\n'), isEmpty);
    await phone.end();
    semantics.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}

/// The app on a phone, and what the system of the phone shows around it.
final class _Phone {
  _Phone(this.tester, this.app, this.model) {
    // As after the installation. What the system keeps is put back after a kill.
    app.native.sandbox.state = FakeSandbox.statusOf(SandboxPhase.missing);
    if (app.isAndroid) {
      app.phone
        ..switches[PhoneAbility.screen] = SwitchState.off
        ..setPermission(PhoneAbility.screen, PermissionState.notAsked)
        ..apps.installed.add(const PhoneApp(id: _clock, name: 'Clock'))
        ..screen.view = _clockShows('No alarms');
      app.phone.screen.onAct = (_) =>
          app.phone.screen.view = _clockShows('0 seconds');
    }
    _dressUp();
  }

  static const _clock = 'com.android.deskclock';

  static ScreenView _clockShows(String page) => ScreenView(
    appId: _clock,
    app: 'Clock',
    width: 1080,
    height: 2400,
    elements: [
      ScreenElement(id: 1, kind: 'text', x: 540, y: 900, text: page),
      for (final (index, tab) in ['Alarm', 'Stopwatch'].indexed)
        ScreenElement(
          id: index + 2,
          kind: 'tab',
          x: 150 + index * 700,
          y: 2300,
          text: tab,
          isClickable: true,
        ),
    ],
  );

  final WidgetTester tester;
  final AppPhone app;
  final ModelServer model;
  late final _walker = Walker(
    tester,
    size: const Size(412, 915),
    isIos: !app.isAndroid,
    patience: const Duration(seconds: 20),
    pause: const Duration(milliseconds: 100),
  );
  late final _companion = Companion(
    model,
    hermes: HermesGuest(port: app.hermesPort),
    openClaw: OpenClawGuest(port: app.openClawPort),
  );

  String _answer = '';
  bool _isShadeOpen = false;

  /// How often the agent has opened the clock, as far as somebody has looked.
  int _clocks = 0;
  bool _isInClock = false;

  /// What the keyboard has written on the bar of the agent.
  String _typed = '';

  void _dressUp() {
    final native = app.native;
    native.lock.person = null;
    native.sandbox.onRun = (command) =>
        FakeSandbox.result('hello from aarch64\n');
  }

  /// Takes a step. False when the rest of the chapter needs a real phone.
  Future<bool> take(JourneyStep step) async {
    final argument = step.argument.replaceAll(r'$answer', _answer);
    switch (step.verb) {
      case 'open':
        if (app.app != null) _move(isForeground: false);
        await _kill();
        await app.open();
        await tester.show(app);
        _companion;
      case 'kill':
        await _kill();
      case 'tap' when _isOut:
        await _tapAbove(argument);
      case 'type':
        expect(app.native.screen.question?.reply, isNotNull);
        _typed = argument;
      case 'keyboard':
        break;
      case 'tap':
        await _walker.tap(argument);
      case 'see' when _said() != null:
        expect(_said(), contains(argument));
      // On a real phone the clock itself is in front now, below the bar.
      case 'see' when argument == 'Alarm' && !_isInClock:
        await eventually(() => app.phone.apps.opened.length > _clocks);
        _clocks = app.phone.apps.opened.length;
        _isInClock = true;
        app.native.screen.bar = (agentName: 'Molty', step: '', labels: _labels);
        _move(isForeground: false);
      case 'see' when _isOut:
        await eventually(() => _above().any((it) => it.startsWith(argument)));
      case 'see':
        await _walker.see(argument);
      case 'await' when _isShadeOpen:
        // Comes minutes later.
        _isShadeOpen = false;
        return false;
      case 'await':
        await _walker.see(argument);
      case 'gone' when _isOut:
        await eventually(() => !_above().any((it) => it.startsWith(argument)));
      case 'gone':
        await eventually(() => _walker.look(argument) == null);
      case 'read':
        _answer = _walker.said(await _walker.see(argument)).join(' ');
      case 'write':
        await _walker.write(
          argument.replaceFirst(
            RegExp(r'http://[\d.]+:8811/v1'),
            model.address,
          ),
        );
      case 'drag' when app.native.system.state.isForeground:
        final [direction, ...from] = argument.split(' ');
        await _walker.drag(direction, from.isEmpty ? null : from.join(' '));
      // Only puts the keyboard of the system away.
      case 'back' when _isOut:
        break;
      case 'back':
        await _walker.goBack();
      case 'leave':
        _move(isForeground: false);
      case 'return':
        _move(isForeground: true);
      case 'link':
        app.native.system.emit(
          Launched(
            launch: NativeLaunch(
              kind: NativeLaunchKind.link,
              uri: argument,
              files: const [],
            ),
          ),
        );
      case 'ask':
        _answer = await _ask(argument);
      case 'shell':
        await _command(argument);
      case 'shot' || 'drag' || 'allow' || 'allow-if-asked':
        break;
      default:
        fail('Unknown step');
    }
    if (app.native.system.state.isForeground) {
      await _walker.rest();
    } else {
      // Nothing is drawn now.
      await Future<void>.delayed(_walker.pause);
    }
    return true;
  }

  Future<String> _ask(String what) async {
    final lock = app.native.lock;
    switch (what) {
      case 'face/on':
        lock.way = NativeLockKind.face;
      case 'face/match':
        lock.answer(NativeUnlock.yes);
      case final what when what.startsWith(_connect):
        return _companion.take(
          '$_connect${_atHome(what.substring(_connect.length))}',
        );
      default:
        return _companion.take(what);
    }
    return 'ok';
  }

  static const _connect = 'openclaw/connect/';

  /// A setup code for this computer. Those it has are addresses in the network of
  /// whoever runs the test, and a client takes no code for a public one.
  String _atHome(String said) {
    final words = said.split(RegExp(r'[\s,]+'))
      ..sort((a, b) => b.length - a.length);
    final code = base64Url.decode(base64Url.normalize(words.first));
    final json = jsonDecode(utf8.decode(code)) as Map<String, Object?>
      ..remove('urls')
      ..['url'] = 'ws://127.0.0.1:${app.openClawPort}';
    return base64Url.encode(utf8.encode(jsonEncode(json)));
  }

  Future<void> _command(String command) async {
    switch (command) {
      case 'locksettings set-pin 1234':
        app.native.lock.way = NativeLockKind.code;
      case 'locksettings clear --old 1234':
        app.native.lock.way = NativeLockKind.none;
      case 'settings put secure accessibility_enabled 1':
        // Without a switch of version 1, the app has to lead there first.
        if (!Directory(app.paths.oldVersion).existsSync()) {
          expect(app.phone.requested, contains(PhoneAbility.screen));
        }
        app.phone.setPermission(PhoneAbility.screen, PermissionState.granted);
      case 'input keyevent ENTER':
        app.native.lock.answer(NativeUnlock.yes);
      case 'cmd statusbar expand-notifications':
        _isShadeOpen = true;
      case 'cmd statusbar collapse':
        _isShadeOpen = false;
    }
  }

  /// What the system says while it is in front of the app.
  String? _said() {
    if (_isShadeOpen) {
      final service = app.native.system.service;
      return [
        service?.title,
        service?.text,
        for (final notice in app.native.notices.shown.values) ...[
          notice.title,
          notice.body,
        ],
      ].nonNulls.join('\n');
    }
    // The box of Face ID says nothing of ours, and the page shows around it.
    final lock = app.native.lock;
    return app.isAndroid && lock.isAsking ? lock.asked.last : null;
  }

  static final _labels = ScreenBarLabels(
    stop: 'Stop',
    goOn: 'Continue',
    paused: 'Paused',
    asking: 'Waiting for you',
  );

  /// Another app is in front, or the home screen.
  bool get _isOut => app.app != null && !app.native.system.state.isForeground;

  /// What lies on the screen of another app, and that app itself.
  Iterable<String> _above() {
    final question = app.native.screen.question;
    final pill = app.native.pill.shown ?? app.native.pill.ended.lastOrNull;
    return [
      if (_isInClock)
        for (final element in app.phone.screen.view.elements) ?element.text,
      if (question != null) ...[
        question.title,
        question.text,
        for (final button in question.buttons) button.label,
        if (question.reply case final reply?) ...[reply.hint, reply.send],
      ],
      if (pill != null) '${pill.agent}: ${pill.step}',
    ];
  }

  Future<void> _tapAbove(String name) async {
    await eventually(() => _above().contains(name));
    final screen = app.native.screen;
    if (app.native.pill.shown case final pill? when name.startsWith('Molty')) {
      _move(isForeground: true);
      return app.native.notices.open(pill.id);
    }
    final ScreenQuestion(:reply, :buttons) = screen.question!;
    if (name == reply?.send) return screen.answer(reply!.id, text: _typed);
    for (final button in buttons) {
      if (button.label == name) return screen.answer(button.id);
    }
    // The field, for which the keyboard comes.
    expect(name, reply?.hint);
  }

  void _move({required bool isForeground}) {
    if (isForeground && _isInClock) {
      _isInClock = false;
      app.native.screen.bar = null;
    }
    if (app.native.system.state.isForeground == isForeground) return;
    app.change(isForeground: isForeground);
    _show(isForeground);
  }

  void _show(bool isForeground) {
    const way = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    for (final state
        in isForeground
            ? [...way.reversed.skip(1), AppLifecycleState.resumed]
            : way) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> _kill() async {
    if (app.app == null) return;
    final before = app.native;
    // A window that nobody sees draws nothing, not even that it is empty now.
    if (!before.system.state.isForeground) _show(true);
    await tester.leave();
    await app.kill();
    app.native
      ..lock.way = before.lock.way
      ..sandbox.state = before.sandbox.state;
    _dressUp();
  }

  Future<void> end() async {
    await _companion.hermes.close();
    await _companion.openClaw.close();
    await tester.leave();
    await app.endProcess();
  }
}
