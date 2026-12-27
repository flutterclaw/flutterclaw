import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../local/support.dart' show obedientModel;
import 'support.dart';

/// Every timer that somebody in this zone waits for.
final class _Waiting {
  final Set<_Watched> timers = {};

  /// Makes short work of the waits that begin from now on.
  bool isHasty = false;

  ZoneSpecification get zone => ZoneSpecification(
    createTimer: (self, parent, zone, duration, run) {
      late final _Watched timer;
      timer = _Watched(
        this,
        '$duration once\n${StackTrace.current}',
        parent.createTimer(zone, isHasty ? duration ~/ 100 : duration, () {
          timers.remove(timer);
          run();
        }),
      );
      timers.add(timer);
      return timer;
    },
    createPeriodicTimer: (self, parent, zone, period, run) {
      final timer = _Watched(
        this,
        '$period again and again\n${StackTrace.current}',
        parent.createPeriodicTimer(zone, period, run),
      );
      timers.add(timer);
      return timer;
    },
  );
}

final class _Watched implements Timer {
  _Watched(this._all, this.what, this._timer);

  final _Waiting _all;
  final String what;
  final Timer _timer;

  @override
  void cancel() {
    _all.timers.remove(this);
    _timer.cancel();
  }

  @override
  bool get isActive => _timer.isActive;

  @override
  int get tick => _timer.tick;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final isAndroid in [true, false]) {
    test('with nobody looking and nothing to do nothing wakes the '
        '${isAndroid ? 'Android' : 'iOS'} app', () async {
      final phone = AppPhone(isAndroid: isAndroid, llm: obedientModel);
      final waiting = _Waiting();
      await runZoned(phone.open, zoneSpecification: waiting.zone);
      expect(phone.core.phone.state.value, isA<PhoneReady>());
      waiting.isHasty = true;
      phone.change(isForeground: false);
      await eventually(
        () => waiting.timers.isEmpty && !phone.core.works.life.orders.isServing,
      ).onError((_, _) {});
      expect([for (final timer in waiting.timers) timer.what], isEmpty);
    });
  }
}
