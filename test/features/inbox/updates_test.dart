import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/look/node_offers.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/features/inbox/network_way.dart';
import 'package:flutterclaw/features/inbox/updates.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/generated/words_en.dart';

import '../../support/app_harness.dart';
import 'outside_samples.dart';

void main() {
  final now = DateTime(2026, 3, 18, 9, 41);

  Routine routine(
    String id, {
    DateTime? at,
    RoutineResult? result = RoutineResult.ok,
  }) => Routine(
    machineId: 'phone',
    agentId: 'main',
    id: id,
    name: id,
    timing: const RunEvery(Duration(hours: 1)),
    lastRunAt: at,
    lastResult: result,
  );

  ChannelView channel(
    String state, {
    bool isEnabled = true,
    ChannelFault? fault,
  }) => ChannelView(
    id: 'slack',
    name: 'Slack',
    isConfigured: true,
    isEnabled: isEnabled,
    state: state,
    fault: fault,
  );

  List<Update> collect({
    List<Routine> routines = const [],
    List<ChannelView> channels = const [],
    List<NodeSummary> helpers = const [],
    List<ProviderView> accounts = const [],
    List<ChatUpdate> chats = const [],
    DateTime? oldVersionKeptUntil,
    MigrationReport? moreMoved,
    String? oldWhatsApp,
    MachineLink link = const LinkUp(),
    Trouble? warning,
  }) {
    final world = TestApp()..fillWithSamples();
    return collectUpdates(
      now: now,
      machines: [(machine: world.studio, link: link, warning: warning)],
      routines: routines,
      channels: channels,
      helpers: helpers,
      accounts: accounts,
      chats: chats,
      oldVersionKeptUntil: oldVersionKeptUntil,
      moreMoved: moreMoved,
      oldWhatsApp: oldWhatsApp,
    );
  }

  group('what counts as news', () {
    test('the data of version 1, once a month has passed', () {
      List<Update> after(Duration time) =>
          collect(oldVersionKeptUntil: now.subtract(time));
      expect(after(const Duration(minutes: -1)), isEmpty);
      expect(after(Duration.zero).single, isA<OldVersionUpdate>());
      // It is said once, and also to somebody who comes much later.
      final late = after(const Duration(days: 60));
      expect(late.single, isA<OldVersionUpdate>());
      final memory = UpdateMemory(TestApp().preferences);
      memory.clear([late.single.id], all: late);
      expect(memory.shown(after(const Duration(days: 90))), isEmpty);
      // Also after more news than is kept has been cleared away.
      memory.clear([for (var i = 0; i < 900; i++) 'routine $i'], all: late);
      expect(memory.shown(after(const Duration(days: 400))), isEmpty);
    });

    test('what 2.0.0 left behind of version 1, once it is here', () {
      List<Update> after(Duration time) => collect(
        moreMoved: MigrationReport(
          finishedAt: now.subtract(time),
          counts: const MigrationCounts(routines: 3),
        ),
      );
      // Also for somebody who comes much later.
      final late = after(const Duration(days: 60));
      expect(late.single, isA<MoreMovedUpdate>());
      final memory = UpdateMemory(TestApp().preferences);
      memory.clear([late.single.id], all: late);
      expect(memory.shown(after(const Duration(days: 90))), isEmpty);
    });

    test('the link to WhatsApp of version 1, while it waits', () {
      final updates = collect(oldWhatsApp: '34600000000');
      expect(
        updates.single,
        isA<OldWhatsAppUpdate>().having(
          (update) => update.number,
          'number',
          '34600000000',
        ),
      );
      // Cleared away, it stays away for as long as it waits.
      final memory = UpdateMemory(TestApp().preferences);
      memory.clear([updates.single.id], all: updates);
      expect(memory.shown(collect(oldWhatsApp: '34600000000')), isEmpty);
    });

    test('routines that ran in the last week, newest first', () {
      final updates = collect(
        routines: [
          routine('old', at: now.subtract(const Duration(days: 8))),
          routine('early', at: now.subtract(const Duration(hours: 5))),
          routine('late', at: now.subtract(const Duration(hours: 1))),
          routine('never'),
          routine('runs', at: now, result: RoutineResult.running),
          routine('skipped', at: now, result: RoutineResult.skipped),
        ],
      );
      expect(
        [for (final u in updates) (u as RoutineUpdate).routine.id],
        ['late', 'early'],
      );
    });

    test('what has to be repaired comes first', () {
      final updates = collect(
        link: const LinkBlocked(Trouble(TroubleKind.signedOut)),
        channels: [channel('needs_attention')],
        routines: [routine('a', at: now)],
      );
      expect(updates, [
        isA<MachineUpdate>().having((u) => u.isSignedOut, 'signed out', true),
        isA<ChannelUpdate>(),
        isA<RoutineUpdate>(),
      ]);
    });

    test('a messenger that works with a fault is one', () {
      expect(
        collect(
          channels: [
            channel('connected', fault: ChannelFault.messageContentIntent),
          ],
        ),
        [isA<ChannelUpdate>()],
      );
      expect(collect(channels: [channel('connected')]), isEmpty);
    });

    test('a messenger that is off, or only gone for a moment, is none', () {
      expect(
        collect(channels: [channel('needs_attention', isEnabled: false)]),
        isEmpty,
      );
      expect(collect(channels: [channel('reconnecting')]), isEmpty);
    });

    test('accounts that the user has to see to', () {
      ProviderView account(String id, LlmFailure? failure) => ProviderView(
        id: id,
        name: id,
        baseUrl: Uri.https('api.example.com'),
        auth: const {ProviderAuth.apiKey},
        isConfigured: true,
        problem: failure == null ? null : LlmException(failure, 'No.'),
      );
      final updates = collect(
        accounts: [
          account('fine', null),
          account('refused', LlmFailure.auth),
          account('empty', LlmFailure.billing),
          // It may work the next time.
          account('overloaded', LlmFailure.overloaded),
        ],
      );
      expect(
        [for (final update in updates) (update as AccountUpdate).account.id],
        ['refused', 'empty'],
      );
    });

    test('a machine that does not take what is lent, unless it is blocked', () {
      const waits = Trouble(TroubleKind.waitingForApproval);
      expect(collect(warning: waits).single, isA<LendingUpdate>());
      expect(
        collect(
          warning: waits,
          link: const LinkBlocked(Trouble(TroubleKind.signedOut)),
        ).single,
        isA<MachineUpdate>(),
      );
    });

    test('chats that broke off, and each time anew', () {
      const chat = ChatSummary(
        ref: ChatRef(machineId: 'phone', agentId: 'main', chatId: 'c'),
      );
      final late = ChatUpdate(chat, failedAt: now);
      final early = ChatUpdate(
        chat,
        failedAt: now.subtract(const Duration(hours: 2)),
      );
      final old = ChatUpdate(
        chat,
        failedAt: now.subtract(const Duration(days: 9)),
      );
      expect(early.id, isNot(late.id));
      expect(collect(chats: [old, early, late]), [late, early]);
    });

    test(
      'a device that waits for an answer is not here but among the needs',
      () {
        final at = now.subtract(const Duration(days: 1));
        expect(collect(helpers: [helperSample(approvedAt: at)]), isEmpty);
        expect(
          collect(
            helpers: [helperSample(pending: const [], approvedAt: at)],
          ),
          hasLength(1),
        );
      },
    );
  });

  group('what the user has seen', () {
    late Preferences preferences;
    late UpdateMemory memory;
    setUp(() {
      preferences = Preferences.inMemory();
      memory = UpdateMemory(preferences);
    });

    final first = [RoutineUpdate(routine('a', at: now))];

    test('nothing is marked at the very first time', () {
      expect(memory.unseen(first), isEmpty);
      memory.see(first);
      final next = [...first, RoutineUpdate(routine('b', at: now))];
      expect(memory.unseen(next), {next.last.id});
      memory.see(next);
      expect(memory.unseen(next), isEmpty);
    });

    test('seeing nothing counts as the first time as well', () {
      memory.see(const []);
      expect(memory.unseen(first), hasLength(1));
    });

    test('the next run of the same routine is new', () {
      memory
        ..see(first)
        ..clear([first.single.id], all: first);
      final next = [
        RoutineUpdate(routine('a', at: now.add(const Duration(hours: 1)))),
      ];
      expect(memory.shown(first), isEmpty);
      expect(memory.shown(next), next);
      expect(memory.unseen(next), hasLength(1));
    });

    test('cleared ones come back when the user takes it back', () {
      memory.clear([first.single.id], all: first);
      expect(memory.shown(first), isEmpty);
      memory.restore([first.single.id]);
      expect(memory.shown(first), first);
    });

    test('a problem that was repaired is news when it comes back', () {
      final broken = [ChannelUpdate(channel('needs_attention'))];
      memory.clear([broken.single.id], all: broken);
      expect(memory.shown(broken), isEmpty);
      // Something else is cleared while it works.
      memory.clear([first.single.id], all: first);
      expect(memory.shown(broken), broken);
    });

    test('damaged notes count as none', () {
      preferences.text('inbox_seen').value = '{';
      preferences.text('inbox_cleared').value = '7';
      expect(memory.shown(first), first);
      expect(memory.unseen(first), hasLength(1));
    });

    test('old notes are forgotten', () {
      memory.clear([for (var i = 0; i < 900; i++) 'routine $i'], all: const []);
      expect(preferences.text('inbox_cleared').value!.length, lessThan(8000));
    });
  });

  test('says how somebody is connected', () {
    expect(NetworkWay.of('127.0.0.1'), NetworkWay.here);
    expect(NetworkWay.of('::1'), NetworkWay.here);
    expect(NetworkWay.of('192.168.1.12'), NetworkWay.local);
    expect(NetworkWay.of('192.168.1.12:50122'), NetworkWay.local);
    expect(NetworkWay.of('::ffff:10.0.0.4'), NetworkWay.local);
    expect(NetworkWay.of('172.20.1.1'), NetworkWay.local);
    expect(NetworkWay.of('fe80::1%wlan0'), NetworkWay.local);
    expect(NetworkWay.of('100.101.7.20'), NetworkWay.vpn);
    expect(NetworkWay.of('fd7a:115c:a1e0::1'), NetworkWay.vpn);
    expect(NetworkWay.of('100.200.7.20'), NetworkWay.outside);
    expect(NetworkWay.of('172.40.1.1'), NetworkWay.outside);
    expect(NetworkWay.of('8.8.8.8'), NetworkWay.outside);
    expect(NetworkWay.of('something.example'), NetworkWay.outside);
    expect(NetworkWay.of(''), NetworkWay.outside);
  });

  test('names what a device offers, and hides nothing unknown', () {
    final words = WordsEn();
    expect(
      offersOf(words, [
        'camera.snap',
        'camera.clip',
        'x.y\u202E',
        'system.run',
      ]),
      ['Camera', 'x.y⟨U+202E⟩', 'Command line'],
    );
    expect(offersCommandLine(['system.notify', 'camera.snap']), isFalse);
    expect(offersCommandLine(['system.run']), isTrue);
  });
}
