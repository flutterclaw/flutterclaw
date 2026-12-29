import 'package:fc_llm/fc_llm.dart' show LlmUsage, ModelRef;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart';
import 'package:flutterclaw/app/state/transfer_run.dart';
import 'package:flutterclaw/features/settings/advanced_fields.dart';
import 'package:flutterclaw/features/settings/attention.dart';
import 'package:flutterclaw/features/settings/usage_summary.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

UsageRow _row(DateTime day, String agent, int tokens, {double? cost}) =>
    UsageRow(
      day: day.toIso8601String().substring(0, 10),
      agentId: agent,
      model: const ModelRef('anthropic', 'claude'),
      source: 'chat',
      usage: LlmUsage(input: tokens),
      costUsd: cost,
    );

void main() {
  group('what needs the user first', () {
    List<Attention> attention({
      PhoneState phone = const PhoneReady(),
      NoticePermission notices = NoticePermission.granted,
      bool hasRoutines = false,
      List<ProviderView>? accounts,
    }) => attentionFor(
      phone: phone,
      accounts: accounts ?? sampleAccounts,
      machines: const [],
      notices: notices,
      hasRoutines: hasRoutines,
    );

    test('nothing, when all is well', () {
      expect(attention(), isEmpty);
    });

    test('a missing account, but only once the phone is ready', () {
      expect(attention(accounts: []).single, isA<NoAccount>());
      expect(attention(accounts: [], phone: const PhoneStarting()), isEmpty);
    });

    test('notifications that are off count only if a routine would tell', () {
      expect(attention(notices: NoticePermission.denied), isEmpty);
      expect(
        attention(notices: NoticePermission.denied, hasRoutines: true).single,
        isA<NoticesAreOff>(),
      );
    });
  });

  group('usage', () {
    final now = DateTime(2026, 3, 18, 9);

    test('has every day of the range, also the quiet ones', () {
      final summary = UsageSummary.of(
        [
          _row(now, 'a', 100, cost: 1),
          _row(now.subtract(const Duration(days: 2)), 'b', 300, cost: 2),
          _row(now.subtract(const Duration(days: 20)), 'a', 999, cost: 9),
        ],
        now,
        7,
      );
      expect(summary.days, hasLength(7));
      expect(summary.tokens, 400);
      expect(summary.cost, 3);
      expect(summary.byAgent.map((share) => share.id), ['b', 'a']);
      expect(summary.hasUnpriced, isFalse);
    });

    test('says when a model has no known price', () {
      expect(UsageSummary.of([_row(now, 'a', 5)], now, 7).hasUnpriced, isTrue);
      expect(UsageSummary.of(const [], now, 7).isEmpty, isTrue);
    });
  });

  group('advanced settings', () {
    SettingField field(String path) =>
        settingFields.firstWhere((field) => field.path == path);

    test('are read from the schema of the runtime', () {
      expect(field('approvals.mode').kind, SettingKind.choice);
      expect(field('gateway.port').kind, SettingKind.integer);
    });

    test('take only what their schema allows', () {
      final port = field('gateway.port');
      expect(port.parse('abc').problem, isNotNull);
      expect(port.parse('${port.maximum! + 1}').problem, isNotNull);
      expect(port.parse('9000'), (value: 9000, problem: null, detail: null));
    });

    test('with entries of their own are written as JSON', () {
      final providers = field('providers');
      expect(providers.kind, SettingKind.map);
      expect(providers.parse('{"home": {"context_window": 32768}}').value, {
        'home': {'context_window': 32768},
      });
      expect(providers.parse('{}'), (value: null, problem: null, detail: null));
      // As some keyboards write them.
      expect(field('approvals.tools').parse('{“send_*”: “ask”}').value, {
        'send_*': 'ask',
      });
      expect(providers.parse('{"home": ').problem, SettingProblem.notJson);
      expect(providers.parse('[]').problem, SettingProblem.notJson);
    });

    test('with entries of their own are checked before they are saved', () {
      final small = field('providers')
          .parse('{"home": {"context_window": 12}}');
      expect(small.problem, SettingProblem.wrongForm);
      expect(small.detail, 'home.context_window must be at least 1024');
      final rule = field('approvals.tools').parse('{"send_*": "maybe"}');
      expect(rule.detail, contains('allow, ask, deny'));
    });

    test('show what is stored, also what does not fit', () async {
      final settings = FakeThisPhone().settings;
      await settings.set('providers', {
        'home': {'context_window': 'big'},
      });
      expect(field('providers').jsonIn(settings), contains('"big"'));
      settings.all.value = const ConfigSnapshot(
        values: {
          'approvals': {
            'tools': {'send_*': 'ask'},
          },
        },
        hash: '1',
      );
      expect(
        field('approvals.tools').jsonIn(settings),
        contains('"send_*": "ask"'),
      );
    });

    test('that change nothing on iOS are only there on Android', () {
      Iterable<String> energy({required bool isAndroid}) =>
          settingFieldsFor(isAndroid: isAndroid)
              .map((field) => field.path)
              .where((path) => path.startsWith('energy.'));
      expect(energy(isAndroid: true), [
        'energy.mode',
        'energy.reliability',
        'energy.cheaper_model',
      ]);
      expect(energy(isAndroid: false), ['energy.mode', 'energy.cheaper_model']);
    });

    test('are found by their name and by the name Hermes uses', () {
      expect(field('gateway.port').matches(['gateway.po']), isTrue);
      expect(field('gateway.port').matches(['zzz']), isFalse);
    });
  });

  group('a backup being made', () {
    test('goes from waiting to done', () async {
      final storage = FakeThisPhone().storage;
      final run = TransferRun();
      final seen = <TransferState>[];
      run.addListener(() => seen.add(run.value));
      await run.start(storage.backUp);
      expect(seen.first, isA<TransferRunning>());
      expect(run.value, isA<TransferDone>());
    });

    test('can be tried again after it failed', () async {
      final phone = FakeThisPhone()
        ..nextTrouble = const Trouble(TroubleKind.broken, detail: 'no space');
      final run = TransferRun();
      await run.start(phone.storage.backUp);
      expect(run.value, isA<TransferFailed>());
      await run.start(phone.storage.backUp);
      expect(run.value, isA<TransferDone>());
    });
  });
}
