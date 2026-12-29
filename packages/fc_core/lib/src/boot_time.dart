import 'dart:ffi';
import 'dart:io';

/// The time since the system started, with the time the phone was asleep.
///
/// A [Stopwatch] stands still while the processor sleeps. A phone in a pocket
/// does that most of the time, and a connection that looks fresh by such a
/// clock died long ago. It is what `SystemClock.elapsedRealtime` is on Android.
abstract final class BootTime {
  static final Duration? Function() _read = _find();
  static final Stopwatch _stopwatch = Stopwatch()..start();

  static Duration now() => _read() ?? _stopwatch.elapsed;

  /// Whether the system has such a clock.
  static bool get isKnown => _read() != null;

  static Duration? Function() _find() {
    final id = switch (Platform.operatingSystem) {
      // CLOCK_BOOTTIME.
      'android' || 'linux' => 7,
      // CLOCK_MONOTONIC, which counts the sleep on the systems of Apple.
      'ios' || 'macos' => 6,
      _ => null,
    };
    if (id == null) return () => null;
    try {
      final system = DynamicLibrary.process();
      final read = system
          .lookupFunction<
            Int Function(Int, Pointer<_Time>),
            int Function(int, Pointer<_Time>)
          >('clock_gettime', isLeaf: true);
      final reserve = system
          .lookupFunction<
            Pointer<_Time> Function(Size, Size),
            Pointer<_Time> Function(int, int)
          >('calloc');
      // Kept as long as the isolate lives.
      final time = reserve(1, sizeOf<_Time>());
      if (time == nullptr) return () => null;
      return () => read(id, time) == 0
          ? Duration(
              seconds: time.ref.seconds,
              microseconds: time.ref.nanoseconds ~/ 1000,
            )
          : null;
    } on ArgumentError {
      return () => null;
    }
  }
}

/// `struct timespec`.
final class _Time extends Struct {
  @Long()
  external int seconds;

  @Long()
  external int nanoseconds;
}
