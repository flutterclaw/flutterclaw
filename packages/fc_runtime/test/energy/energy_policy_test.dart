import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/energy/energy_policy.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

DeviceStatus _phone({
  int? battery = 80,
  bool? isCharging = false,
  bool isSaving = false,
  ThermalLevel thermal = ThermalLevel.nominal,
  bool isOnline = true,
  bool isMetered = false,
  bool isForeground = true,
}) => DeviceStatus(
  batteryPercent: battery,
  isCharging: isCharging,
  isLowPowerMode: isSaving,
  thermal: thermal,
  isOnline: isOnline,
  isMetered: isMetered,
  isForeground: isForeground,
);

EnergyState _stateOf(DeviceStatus status) =>
    EnergyPolicy.stateOf(status, EnergyPolicy.bandOf(status));

void main() {
  test('the level follows from the phone, the worst news first', () {
    for (final (status, level, reason) in [
      (_phone(), EnergyLevel.balanced, EnergyReason.usual),
      (_phone(battery: 20), EnergyLevel.balanced, EnergyReason.usual),
      (_phone(battery: 19), EnergyLevel.saver, EnergyReason.lowBattery),
      (_phone(battery: 5), EnergyLevel.saver, EnergyReason.lowBattery),
      (_phone(battery: 4), EnergyLevel.paused, EnergyReason.emptyBattery),
      (
        _phone(isCharging: true),
        EnergyLevel.performance,
        EnergyReason.charging,
      ),
      (
        _phone(battery: 3, isCharging: true),
        EnergyLevel.performance,
        EnergyReason.charging,
      ),
      (_phone(isSaving: true), EnergyLevel.saver, EnergyReason.lowPowerMode),
      (
        _phone(isSaving: true, isCharging: true),
        EnergyLevel.saver,
        EnergyReason.lowPowerMode,
      ),
      (
        _phone(isSaving: true, battery: 3),
        EnergyLevel.paused,
        EnergyReason.emptyBattery,
      ),
      (
        _phone(thermal: ThermalLevel.fair, isCharging: true),
        EnergyLevel.performance,
        EnergyReason.charging,
      ),
      (
        _phone(thermal: ThermalLevel.serious, isCharging: true),
        EnergyLevel.saver,
        EnergyReason.warm,
      ),
      (
        _phone(thermal: ThermalLevel.critical, isCharging: true),
        EnergyLevel.paused,
        EnergyReason.overheated,
      ),
      // A computer without a battery, or a phone that has not said anything.
      (
        _phone(battery: null, isCharging: null),
        EnergyLevel.balanced,
        EnergyReason.usual,
      ),
      (const DeviceStatus(), EnergyLevel.balanced, EnergyReason.usual),
    ]) {
      final state = _stateOf(status);
      expect((state.level, state.reason), (level, reason));
    }
  });

  test('each level allows no more than the one above it', () {
    final states = [
      _stateOf(_phone(battery: 3)),
      _stateOf(_phone(isSaving: true)),
      _stateOf(_phone()),
      _stateOf(_phone(isCharging: true)),
    ];
    expect([for (final s in states) s.level], EnergyLevel.values);
    expect([for (final s in states) s.limits.sessions], [2, 2, 3, 3]);
    expect([for (final s in states) s.limits.parallelTools], [1, 2, 3, 3]);
    expect(
      [for (final s in states) s.limits.runsUnattended],
      [false, true, true, true],
    );
    expect(
      [for (final s in states) s.limits.runsMaintenance],
      [false, false, true, true],
    );
    expect(
      [for (final s in states) s.limits.prefetches],
      [false, false, false, true],
    );
  });

  test('nothing is loaded ahead over a network that costs money', () {
    bool prefetches({bool isMetered = false, bool isOnline = true}) => _stateOf(
      _phone(isCharging: true, isMetered: isMetered, isOnline: isOnline),
    ).limits.prefetches;
    expect(prefetches(), isTrue);
    expect(prefetches(isMetered: true), isFalse);
    expect(prefetches(isOnline: false), isFalse);
  });

  test('a user who looks waits seconds, a phone in a pocket minutes', () {
    Duration wait(DeviceStatus status) => _stateOf(status).limits.longestRetry;
    expect(wait(_phone()), const Duration(seconds: 15));
    expect(wait(_phone(isSaving: true)), const Duration(minutes: 1));
    expect(
      wait(_phone(isCharging: true, isForeground: false)),
      const Duration(minutes: 1),
    );
    expect(wait(_phone(isForeground: false)), const Duration(minutes: 5));
    for (final tired in [
      _phone(isSaving: true, isForeground: false),
      _phone(battery: 10, isForeground: false),
      _phone(battery: 2, isForeground: false),
    ]) {
      expect(wait(tired), const Duration(minutes: 15));
    }
  });

  group('a battery around a limit', () {
    late FakeHost host;
    late LocalEnergy energy;
    late List<EnergyLevel> changes;

    setUp(() {
      host = FakeHost();
      energy = LocalEnergy(host);
      changes = [];
      final subscription = energy.changes.listen((s) => changes.add(s.level));
      addTearDown(subscription.cancel);
    });

    void battery(List<int?> percents, {bool isCharging = false}) {
      for (final percent in percents) {
        host.status = _phone(battery: percent, isCharging: isCharging);
      }
    }

    test('does not flap', () {
      battery([21, 20, 19, 20, 19, 21, 20, 24, 19]);
      expect(changes, [EnergyLevel.saver]);
      battery([25]);
      expect(energy.state.level, EnergyLevel.balanced);
      changes.clear();
      battery([6, 5, 4, 5, 4, 7, 4]);
      expect(changes, [EnergyLevel.saver, EnergyLevel.paused]);
      battery([8, 9]);
      expect(energy.state.reason, EnergyReason.lowBattery);
    });

    test('only remembers the battery, not another reason to save', () {
      host.status = _phone(battery: 22, isSaving: true);
      expect(energy.state.reason, EnergyReason.lowPowerMode);
      // It was never low, so nothing holds it back any more.
      host.status = _phone(battery: 22);
      expect(energy.state.level, EnergyLevel.balanced);
    });

    test('starts anew with the charger, and when it cannot be read', () {
      battery([3]);
      battery([3], isCharging: true);
      battery([9]);
      expect(energy.state.level, EnergyLevel.saver);
      battery([4, 30, 22]);
      expect(energy.state.level, EnergyLevel.balanced);
      battery([19, null, 22]);
      expect(energy.state.level, EnergyLevel.balanced);
    });

    test('tells only what is new', () {
      battery([90, 89, 88, 87]);
      expect(changes, isEmpty);
      host.status = _phone(battery: 87, isForeground: false);
      // The level is the same, but a channel may wait longer now.
      expect(changes, [EnergyLevel.balanced]);
    });
  });

  test('every listener hears every change, and none stays behind', () async {
    final host = FakeHost();
    final energy = LocalEnergy(host);
    final heard = <String>[];
    final a = energy.changes.listen((s) => heard.add('a ${s.level.name}'));
    final b = energy.changes.listen((s) => heard.add('b ${s.level.name}'));
    host.status = _phone(battery: 10);
    expect(heard, ['a saver', 'b saver']);
    await a.cancel();
    host.status = _phone(battery: 80);
    expect(heard.last, 'b balanced');
    expect(heard, hasLength(3));
    await b.cancel();
    expect(host.hasListeners, isFalse);
  });
}
