import 'dart:async';

/// Creates one-shot timers. Injected so that watchdogs, timeouts and reconnect
/// delays can be tested without waiting.
typedef TimerFactory = Timer Function(Duration delay, void Function() onTimer);

/// Timers of the current zone.
Timer systemTimer(Duration delay, void Function() onTimer) =>
    Timer(delay, onTimer);
