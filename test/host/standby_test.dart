import 'package:fc_design/fc_design.dart' show AgentHue;
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_runtime/fc_runtime.dart' show WorkKind;
import 'package:fc_runtime/testing.dart' show FakeHostTools;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/host/phone_host.dart';
import 'package:flutterclaw/host/secrets/phone_secrets.dart';
import 'package:flutterclaw/host/work/standby.dart';
import 'package:flutterclaw/words/phone_formats.dart';
import 'package:flutterclaw/words/words.dart';

import 'support.dart';

Standby standby({
  String name = 'Lola',
  ({String name, DateTime at})? next,
  bool canAnswer = true,
}) => (
  agentId: 'phone/lola',
  name: name,
  hue: AgentHue.coral,
  next: next,
  canAnswer: canAnswer,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('while nothing happens', () {
    final now = DateTime(2026, 7, 14, 15);
    final words = lookupWords(const Locale('en'));

    setUpAll(() => PhoneFormats.of('en', is24Hours: true));

    NativeServiceNotice of(Standby? standby) =>
        noticeOfStandby(standby, words, When(words, now, is24Hours: true));

    ({String name, DateTime at}) briefing(DateTime at) =>
        (name: 'Morning briefing', at: at);

    test('it says that the app works, and names no agent', () {
      final notice = of(standby());
      expect(notice.title, 'FlutterClaw is running');
      expect(notice.text, 'Your agents can answer.');
      expect(notice.publicText, isNull);
      expect(notice.orbColors, hasLength(3));
      expect(notice.tint, isNotNull);
      expect(notice.askLabel, 'Ask');
      expect(notice.talkLabel, 'Talk');
      expect(notice.agentId, 'phone/lola');
      expect(notice.isLasting, isTrue);
    });

    test('nothing in it is about ending it', () {
      expect(of(standby()).stopLabel, isNull);
      expect(of(null).stopLabel, isNull);
    });

    test('what comes next has a time that stays true', () {
      String textAt(DateTime at) => of(standby(next: briefing(at))).text;
      expect(
        textAt(DateTime(2026, 7, 15, 7, 30)),
        'Next: 07:30 · Morning briefing',
      );
      expect(
        textAt(DateTime(2026, 7, 16, 7, 30)),
        'Next: Thursday, 07:30 · Morning briefing',
      );
      expect(
        textAt(DateTime(2026, 7, 21, 7, 30)),
        'Next: Jul 21, 07:30 · Morning briefing',
      );
    });

    test('a lock screen that hides things hides the routine', () {
      final notice = of(standby(next: briefing(DateTime(2026, 7, 15, 7, 30))));
      expect(notice.publicText, 'Your agents can answer.');
      expect(notice.title, isNot(contains('briefing')));
    });

    test('an agent that cannot think is not offered', () {
      final notice = of(standby(canAnswer: false));
      expect(notice.askLabel, isNull);
      expect(notice.talkLabel, isNull);
      expect(notice.text, 'No AI account is connected.');
    });

    test('before the agents are known, nothing is kept for later', () {
      final notice = of(null);
      expect(notice.title, 'FlutterClaw is running');
      expect(notice.isLasting, isFalse);
      expect(notice.askLabel, isNull);
    });
  });

  group('the host', () {
    late FakeNative phone;
    late PhoneHost host;

    setUp(() async {
      phone = FakeNative();
      host = await PhoneHost.create(
        native: phone.native,
        tools: FakeHostTools(),
        preferences: Preferences.inMemory(),
        isAndroid: true,
        secrets: PhoneSecrets(MemoryVault()),
        now: () => DateTime(2026, 7, 14, 15),
        patience: const Duration(milliseconds: 20),
      );
    });
    tearDown(() => host.close());

    NativeServiceNotice shown() => phone.system.service!;

    test('shows another agent, and does not repeat itself', () async {
      host
        ..standby = standby()
        ..availability = Availability.always;
      await pumpEventQueue();
      final first = shown();
      expect(first.title, 'FlutterClaw is running');
      host.standby = standby();
      await pumpEventQueue();
      expect(shown(), same(first));
      // Another agent changes the face, not the words.
      host.standby = standby(name: 'Vera');
      await pumpEventQueue();
      expect(shown(), isNot(same(first)));
      expect(shown().title, 'FlutterClaw is running');
    });

    test('says plainly that the agents are paused, with the same face, and '
        'that they are back', () async {
      host
        ..standby = standby()
        ..availability = Availability.always;
      await pumpEventQueue();
      final face = shown().orbColors;
      host.isPaused = true;
      await pumpEventQueue();
      expect(shown().title, 'Your agents are paused');
      expect(shown().text, contains('tries again by itself'));
      expect(shown().orbColors, face);
      expect(shown().isLasting, isFalse);
      expect([shown().stopLabel, shown().askLabel], [null, null]);
      host.isPaused = false;
      await pumpEventQueue();
      expect(shown().title, 'FlutterClaw is running');
    });

    test('a conversation and work can be ended', () async {
      host
        ..standby = standby()
        ..availability = Availability.always
        ..isTalking = true;
      await pumpEventQueue();
      expect(shown().usesMicrophone, isTrue);
      expect(shown().stopLabel, 'Stop');
      host
        ..isTalking = false
        ..availability = Availability.whenOpen;
      final lease = await host.leases.acquire(WorkKind.turn);
      phone.system.emit(
        StatusChanged(status: phone.system.state..isForeground = false),
      );
      await pumpEventQueue();
      expect(shown().title, 'An agent is still working');
      expect(shown().stopLabel, 'Stop');
      expect(shown().isLasting, isFalse);
      await lease.release();
    });
  });
}
