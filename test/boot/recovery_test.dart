import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart' show ManualClock;
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/errors/start_guard.dart';
import 'package:flutterclaw/boot/life/outage_news.dart';
import 'package:flutterclaw/boot/life/recovery.dart';
import 'package:flutterclaw/boot/life/standing_news.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/fake_services.dart';
import '../support/fake_this_phone.dart';

/// What a phone does for its agents while nobody looks at it.
void main() {
  group('agents that do not work', () {
    late LiveValue<PhoneState> state;
    late LiveValue<bool> isVisible;
    late ManualClock clock;
    late Directory root;
    late Preferences preferences;
    late int starts;
    late int told;

    /// What becomes of the next try.
    late PhoneState outcome;

    setUp(() {
      state = LiveValue(const PhoneStarting());
      isVisible = LiveValue(false);
      clock = ManualClock();
      root = Directory.systemTemp.createTempSync('recovery_');
      preferences = Preferences.inMemory();
      starts = 0;
      told = 0;
      outcome = const PhoneBroken('No');
    });
    tearDown(() => root.deleteSync(recursive: true));

    StartGuard guard() =>
        StartGuard(File('${root.path}/starts.json'), now: clock.now)..begin();

    Recovery open({StartGuard? guarded, bool isAndroid = true}) {
      final guard =
          guarded ?? StartGuard(File('${root.path}/none.json'), now: clock.now);
      return Recovery(
        state: state,
        isVisible: isVisible,
        guard: guard,
        clock: clock,
        isAndroid: isAndroid,
        isTold: preferences.flag('told', or: false),
        restart: () async {
          starts++;
          guard.letGo();
          state.value = const PhoneStarting();
          await Future<void>.value();
          state.value = outcome;
        },
        tell: () => told++,
      )..start();
    }

    Future<void> pass(WidgetTester tester, Duration time) async {
      clock.advance(time);
      await tester.pump(time);
    }

    testWidgets('get another chance, later each time', (tester) async {
      final recovery = open();
      state.value = const PhoneBroken('No');
      await tester.pump();
      expect(told, 1);
      const minute = Duration(minutes: 1);
      for (final (i, pause) in [
        ...Recovery.pauses,
        Recovery.pauses.last,
      ].indexed) {
        await pass(tester, pause - minute);
        expect(starts, i, reason: '$pause');
        await pass(tester, minute);
        expect(starts, i + 1, reason: '$pause');
      }
      expect(told, 1, reason: 'Once is enough');
      outcome = const PhoneReady();
      await pass(tester, Recovery.pauses.last);
      final last = starts;
      await pass(tester, const Duration(hours: 3));
      expect(starts, last);
      // They have worked for long, so this is another story.
      state.value = const PhoneBroken('No');
      await tester.pump();
      expect(told, 2);
      await pass(tester, Recovery.pauses.first);
      expect(starts, last + 1);
      unawaited(recovery.close());
    });

    testWidgets('that work for a moment only are no new story', (tester) async {
      final recovery = open();
      state.value = const PhoneBroken('No');
      await tester.pump();
      outcome = const PhoneReady();
      await pass(tester, Recovery.pauses.first);
      expect(state.value, isA<PhoneReady>());
      await pass(tester, const Duration(minutes: 2));
      state.value = const PhoneBroken('No');
      await tester.pump();
      await pass(tester, Recovery.pauses.first);
      expect(starts, 1);
      expect(told, 1);
      unawaited(recovery.close());
    });

    testWidgets('are looked after when the phone wakes up', (tester) async {
      final recovery = open();
      state.value = const PhoneBroken('No');
      await tester.pump();
      // Asleep: the time goes on, and no timer does.
      clock.advance(const Duration(minutes: 10));
      expect(starts, 0);
      recovery
        ..look()
        ..look();
      expect(starts, 1);
      await tester.pump();
      unawaited(recovery.close());
    });

    testWidgets('are told about once, whatever becomes of the process', (
      tester,
    ) async {
      for (var process = 0; process < 3; process++) {
        state = LiveValue(const PhoneBroken('No'));
        final recovery = open();
        await tester.pump();
        unawaited(recovery.close());
      }
      expect(told, 1);
    });

    testWidgets('are no news to somebody who sees them', (tester) async {
      isVisible.value = true;
      final recovery = open();
      state.value = const PhoneBroken('No');
      await tester.pump();
      expect(told, 0);
      isVisible.value = false;
      await tester.pump();
      expect(told, 1);
      unawaited(recovery.close());
    });

    testWidgets('end the app: they wait for the guard, or for the user', (
      tester,
    ) async {
      for (var i = 0; i < StartGuard.limit; i++) {
        guard().close();
      }
      final paused = guard();
      isVisible.value = true;
      final recovery = open(guarded: paused);
      state.value = const PhoneBroken('Three times');
      await tester.pump();
      await pass(tester, StartGuard.pauses.first);
      expect(starts, 0, reason: 'The user is being asked');
      isVisible.value = false;
      await tester.pump();
      expect(starts, 1);
      paused.close();
      unawaited(recovery.close());

      // It has ended the app again.
      state = LiveValue(const PhoneBroken('Four times'));
      final longer = guard();
      final next = open(guarded: longer);
      await pass(tester, StartGuard.pauses.first);
      expect(starts, 1);
      await pass(tester, StartGuard.pauses[1]);
      expect(starts, 2);
      longer.close();
      unawaited(next.close());
    });

    testWidgets('on iOS are no news while the phone is locked', (tester) async {
      final recovery = open(isAndroid: false);
      state.value = const PhoneBroken('The phone is locked.');
      await tester.pump();
      // While something keeps the app awake, the time passes there too.
      await pass(tester, Recovery.pauses.first);
      expect((starts, told), (1, 0));
      // They had worked, and somebody may count on them.
      state.value = const PhoneReady();
      await tester.pump();
      state.value = const PhoneBroken('No');
      await tester.pump();
      expect((starts, told), (1, 1));
      unawaited(recovery.close());
    });
  });

  test('a messenger that needs the user is told once', () async {
    final phone = FakeThisPhone();
    await phone.channels.setEnabled('telegram', enabled: true);
    final telegram = phone.channels.all.value.firstWhere(
      (channel) => channel.id == 'telegram',
    );
    ChannelView as(
      String state, {
      bool isEnabled = true,
      ChannelFault? fault,
    }) => ChannelView(
      id: telegram.id,
      name: telegram.name,
      isConfigured: true,
      isEnabled: isEnabled,
      state: state,
      fault: fault,
    );
    final channels = LiveValue([as('connected')]);
    final isVisible = LiveValue(false);
    final preferences = Preferences.inMemory();
    final news = <String>[];
    StandingNews<ChannelView> open() => StandingNews(
      channels,
      read: standingOfMessengers,
      isVisible: isVisible,
      known: preferences.text('known'),
      tell: (channel) => news.add('tell ${channel.id}'),
      takeBack: (id) => news.add('take back $id'),
    )..start();
    Future<void> become(ChannelView view) async {
      channels.value = [view];
      await pumpEventQueue();
    }

    var watch = open();
    await become(as('connecting'));
    expect(news, isEmpty);
    await become(as('needs_attention'));
    expect(news, ['tell telegram']);
    // It tries again, and so does the next process.
    await become(as('connecting'));
    await become(as('needs_attention'));
    await watch.close();
    watch = open();
    expect(news, ['tell telegram']);
    await become(as('connected'));
    expect(news, ['tell telegram', 'take back telegram']);
    await become(as('needs_attention'));
    expect(news.last, 'tell telegram');
    // The agents say it themselves, and one notification is enough.
    await become(as('needs_attention', fault: ChannelFault.linkEnded));
    expect(news.last, 'take back telegram');
    await become(as('needs_attention'));
    expect(news.last, 'tell telegram');
    news.clear();
    // Whoever opens the app may look at something else, and it is still so.
    isVisible.value = true;
    await pumpEventQueue();
    expect(news, isEmpty);
    await become(as('needs_attention', isEnabled: false));
    expect(news, ['take back telegram']);
    // The app shows it, so it is told when the user leaves without mending it.
    await become(as('needs_attention'));
    expect(news, ['take back telegram']);
    isVisible.value = false;
    await pumpEventQueue();
    expect(news, ['take back telegram', 'tell telegram']);
    await watch.close();
  });

  test('an account without credit is told once, until it works', () async {
    ProviderView as(LlmFailure? failure) => ProviderView(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: Uri.parse('https://api.openai.com/v1'),
      auth: const {ProviderAuth.apiKey},
      isConfigured: true,
      problem: failure == null ? null : LlmException(failure, 'No.'),
    );
    final accounts = LiveValue([as(null)]);
    final news = <String>[];
    final watch = StandingNews<ProviderView>(
      accounts,
      read: standingOfAccounts,
      isVisible: LiveValue(false),
      known: Preferences.inMemory().text('known'),
      tell: (account) => news.add('tell ${account.id}'),
      takeBack: (id) => news.add('take back $id'),
    )..start();
    Future<void> become(LlmFailure? failure) async {
      accounts.value = [as(failure)];
      await pumpEventQueue();
    }

    // The company is overloaded, which passes.
    await become(LlmFailure.overloaded);
    expect(news, isEmpty);
    await become(LlmFailure.billing);
    await become(LlmFailure.billing);
    expect(news, ['tell openai']);
    await become(null);
    expect(news.last, 'take back openai');

    // One that was removed can no longer be repaired. While the agents start
    // there is none, which says nothing.
    await become(LlmFailure.billing);
    news.clear();
    final broken = accounts.value.single;
    accounts.value = const [];
    await pumpEventQueue();
    expect(news, isEmpty);
    accounts.value = [
      ProviderView(
        id: 'other',
        isConfigured: false,
        name: 'Other',
        baseUrl: broken.baseUrl,
        auth: broken.auth,
      ),
    ];
    await pumpEventQueue();
    expect(news, ['take back openai']);
    await watch.close();
  });

  test('an outage is told once, when the service runs again', () async {
    Outage outage(int hour) => Outage(
      from: DateTime(2027, 1, 4, hour),
      to: DateTime(2027, 1, 4, hour + 1),
      reason: OutageReason.phoneOff,
    );
    final outside = FakeOutside()
      ..service = ServiceRun(
        since: DateTime(2027, 1, 4, 5),
        start: ServiceStart.phoneOn,
        outage: outage(4),
      );
    final isServed = LiveValue(false);
    final preferences = Preferences.inMemory();
    final told = <Outage>[];
    OutageNews open() => OutageNews(
      outside: outside,
      isServed: isServed,
      told: preferences.text('told'),
      tell: told.add,
    )..start();

    var news = open();
    await pumpEventQueue();
    expect(told, isEmpty);
    isServed.value = true;
    await pumpEventQueue();
    expect(told, hasLength(1));
    isServed.value = false;
    isServed.value = true;
    await pumpEventQueue();
    await news.close();
    news = open();
    await pumpEventQueue();
    expect(told, hasLength(1));
    outside.service = ServiceRun(
      since: DateTime(2027, 1, 4, 9),
      start: ServiceStart.recovery,
      outage: outage(8),
    );
    isServed
      ..value = false
      ..value = true;
    await pumpEventQueue();
    expect(told, hasLength(2));
    await news.close();
  });
}
