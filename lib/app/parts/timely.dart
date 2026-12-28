import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

/// Builds again when what it shows is no longer true, such as "Next in 5
/// minutes" or "Now". One timer, and none while the page cannot be seen.
class Timely extends StatefulWidget {
  const Timely({required this.staleAfter, required this.builder, super.key});

  /// How long what [builder] returns stays true. Null for ever.
  final Duration? Function() staleAfter;
  final WidgetBuilder builder;

  @override
  State<Timely> createState() => _TimelyState();
}

class _TimelyState extends State<Timely> with WidgetsBindingObserver {
  Timer? _timer;
  ValueListenable<TickerModeData>? _mode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void activate() {
    super.activate();
    _follow();
  }

  /// Not with a dependency: a page that goes out of sight would be built in the
  /// very picture in which another one opens.
  void _follow() {
    final mode = TickerMode.getValuesNotifier(context);
    if (mode == _mode) return;
    _mode?.removeListener(_onMode);
    _mode = mode..addListener(_onMode);
  }

  void _onMode() {
    if (_mode!.value.enabled) return setState(() {});
    _timer?.cancel();
    _timer = null;
  }

  /// Timers stand still while the phone sleeps.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mode?.removeListener(_onMode);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _timer?.cancel();
    final wait = _mode!.value.enabled ? widget.staleAfter() : null;
    _timer = wait == null ? null : Timer(wait, () => setState(() {}));
    return widget.builder(context);
  }
}

/// How much later than necessary [listTimesStaleAfter] tells, so that the next
/// look is not a moment too early.
const Duration listTimesMargin = Duration(milliseconds: 100);

/// How long the short times of a list stay true: "Now" for a minute, "14:02"
/// until midnight, when it becomes "Yesterday".
Duration listTimesStaleAfter(DateTime now, Iterable<DateTime?> times) {
  // Not 24 hours, which is wrong when the clocks change.
  var wait = DateTime(now.year, now.month, now.day + 1).difference(now);
  for (final time in times.nonNulls) {
    final left = const Duration(minutes: 1) - now.difference(time);
    if (left > Duration.zero && left <= const Duration(minutes: 1)) {
      if (left < wait) wait = left;
    }
  }
  return wait + listTimesMargin;
}

/// Shows [child] only when the wait has taken a moment, so that gray shapes do
/// not flash by.
class AfterAMoment extends StatefulWidget {
  const AfterAMoment({required this.child, super.key});

  final Widget child;

  @override
  State<AfterAMoment> createState() => _AfterAMomentState();
}

class _AfterAMomentState extends State<AfterAMoment> {
  late final Timer _timer;
  bool _isDue = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(milliseconds: 200),
      () => setState(() => _isDue = true),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _isDue ? widget.child : const SizedBox.shrink();
}
