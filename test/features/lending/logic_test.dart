import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/lending/history_feed.dart';
import 'package:flutterclaw/features/lending/lending_model.dart';

import '../../support/app_harness.dart';
import 'lending_samples.dart';

void main() {
  const hermes = MachineKind.hermes;
  const openClaw = MachineKind.openClaw;

  test('only what an agent elsewhere can use is offered', () {
    final all = PhoneAbility.values.toSet();
    expect(hermes.lendable(all), [
      PhoneAbility.calendar,
      PhoneAbility.reminders,
      PhoneAbility.contacts,
      PhoneAbility.location,
      PhoneAbility.health,
      PhoneAbility.alarms,
      PhoneAbility.shell,
    ]);
    expect(hermes.canChange(PhoneAbility.contacts), isFalse);
    final others = openClaw.lendable(all);
    expect(others, contains(PhoneAbility.camera));
    expect(others, isNot(contains(PhoneAbility.health)));
    expect(others, isNot(contains(PhoneAbility.clipboard)));
    expect(hermes.lendable({PhoneAbility.location}), [PhoneAbility.location]);
  });

  test('exactly what is carried out for a machine is offered to it', () {
    for (final kind in [hermes, openClaw]) {
      final code = [
        for (final file in Directory(
          'packages/fc_phone/lib/src/lending/${kind.name.toLowerCase()}',
        ).listSync())
          if (file is File) file.readAsStringSync(),
      ].join();
      expect(
        {for (final action in kind.tools) action.name},
        {
          for (final match in RegExp(r'LentAction\.(\w+)').allMatches(code))
            match[1],
        },
      );
    }
  });

  test('a summary leaves out what gives nothing away', () {
    const rules = LendingRules.initial;
    expect(
      openClaw.summarize(rules, [PhoneAbility.notices, PhoneAbility.status]),
      (on: 0, ask: 0),
    );
    expect(hermes.summarize(rules, [PhoneAbility.calendar]), (on: 0, ask: 1));
  });

  test('off is off as a whole where there is one choice', () {
    AbilityAccess off(PhoneAbility ability) => hermes.choose(
      Access.off,
      now: AbilityAccess.ask,
      ability: ability,
      isChange: false,
    );
    expect(off(PhoneAbility.location).isOff, isTrue);
    expect(off(PhoneAbility.calendar).change, Access.ask);
    expect(
      hermes.isOffFor(
        PhoneAbility.location,
        const AbilityAccess(change: Access.ask),
      ),
      isTrue,
    );
  });

  test('rules that allow the same are told apart by their scope too', () {
    const rules = LendingRules.initial;
    expect(allowsTheSame(rules, rules.withScope(const LendingScope())), isTrue);
    expect(
      allowsTheSame(
        rules,
        rules.withScope(const LendingScope(isPlacePrecise: false)),
      ),
      isFalse,
    );
  });

  group('before an access is given', () {
    test('commands that run unasked need a warning', () {
      final steps = stepsTo(
        Access.on,
        current: Access.ask,
        ability: PhoneAbility.shell,
        permission: PermissionState.granted,
      );
      expect(steps.warns, isTrue);
      expect(steps.asksSystem, isFalse);
    });

    test('the system is asked only when something is turned on', () {
      ({bool warns, bool asksSystem}) to(Access next, Access current) =>
          stepsTo(
            next,
            current: current,
            ability: PhoneAbility.calendar,
            permission: PermissionState.notAsked,
          );
      expect(to(Access.ask, Access.off).asksSystem, isTrue);
      expect(to(Access.off, Access.ask).asksSystem, isFalse);
      expect(to(Access.on, Access.ask).asksSystem, isFalse);
    });
  });

  group('the history shown', () {
    late TestApp app;

    setUp(() async {
      app = TestApp();
      await lendToStudio(app);
      addHistory(app);
    });

    test('comes in parts, the newest first', () async {
      final feed = HistoryFeed(app.lending.history, page: 3);
      addTearDown(feed.dispose);
      await pumpEventQueue();
      expect(feed.entries, hasLength(3));
      expect(feed.hasMore, isTrue);
      await feed.more();
      expect(feed.entries, hasLength(5));
      expect(feed.hasMore, isFalse);
    });

    test('can be about one agent, also for what happens then', () async {
      final feed = HistoryFeed(app.lending.history);
      addTearDown(feed.dispose);
      await feed.show(rune);
      expect(feed.entries, hasLength(2));
      app.lendingStore.history
        ..add(
          const LendingRequest(borrower: vera, action: LentAction.locate),
          LendingOutcome.done,
        )
        ..add(
          const LendingRequest(borrower: rune, action: LentAction.locate),
          LendingOutcome.done,
        );
      await pumpEventQueue();
      expect(feed.entries, hasLength(3));
    });

    test('can be cleared', () async {
      final feed = HistoryFeed(app.lending.history);
      addTearDown(feed.dispose);
      await feed.clear();
      expect(feed.entries, isEmpty);
    });

    test('stays when earlier entries cannot be read', () async {
      final history = _Failing(app.lending.history);
      final feed = HistoryFeed(history, page: 3);
      addTearDown(feed.dispose);
      await pumpEventQueue();
      history.fails = true;
      await feed.more();
      expect(feed.entries, hasLength(3));
      expect(feed.trouble, isNotNull);
      expect(feed.isReading, isFalse);
      history.fails = false;
      // Twice in a row reads them once.
      await Future.wait([feed.more(), feed.more()]);
      expect(feed.trouble, isNull);
      expect(feed.entries, hasLength(5));
    });
  });

  test('a part of the scope changes and the rest stays', () {
    const scope = LendingScope(
      calendarIds: {'home'},
      healthMetrics: {HealthMetric.steps},
    );
    final changed = scope
        .withPrecisePlace(false)
        .withMetric(HealthMetric.sleep, true)
        .withMetric(HealthMetric.steps, false);
    expect(changed.calendarIds, {'home'});
    expect(changed.healthMetrics, {HealthMetric.sleep});
    expect(changed.isPlacePrecise, isFalse);
    expect(changed.withCalendars(null).calendarIds, isNull);
  });
}

final class _Failing implements LendingHistory {
  _Failing(this._history);

  final LendingHistory _history;
  bool fails = false;

  @override
  Future<List<LendingEntry>> read({
    String? machineId,
    String? agentId,
    int? before,
    int limit = 50,
  }) => fails
      ? Future.error(const Trouble(TroubleKind.broken))
      : _history.read(
          machineId: machineId,
          agentId: agentId,
          before: before,
          limit: limit,
        );

  @override
  Stream<LendingEntry> get added => _history.added;

  @override
  Future<void> clear({String? machineId}) =>
      _history.clear(machineId: machineId);
}
