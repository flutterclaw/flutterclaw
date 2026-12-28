import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';

/// Counts the frames of the app and measures how long they take.
final class Meter {
  final List<String> _lines = [];

  /// Measures what happens until [action] is over.
  Future<void> of(String name, Future<void> Function() action) async {
    final frames = <FrameTiming>[];
    final before = _processor;
    final clock = Stopwatch()..start();
    SchedulerBinding.instance.addTimingsCallback(frames.addAll);
    await action();
    final lasted = clock.elapsed;
    final after = _processor;
    // They are told in groups, a moment later.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    SchedulerBinding.instance.removeTimingsCallback(frames.addAll);
    final builds = [for (final frame in frames) frame.buildDuration]..sort();
    final rasters = [for (final frame in frames) frame.rasterDuration]..sort();
    final line = [
      name,
      _seconds(lasted),
      '${frames.length}',
      _middle(builds),
      _late(builds),
      if (builds.isEmpty) '' else _millis(builds.last),
      _middle(rasters),
      if (before != null && after != null)
        '${((after - before).inMicroseconds / lasted.inMicroseconds * 100).round()} %'
      else
        'unknown',
      '${ProcessInfo.currentRss >> 20} MB',
    ].join(' | ');
    _lines.add('| $line |');
    // ignore: avoid_print
    print('| $line |');
  }

  /// Prints all of it as one table.
  void tell() {
    // ignore: avoid_print
    print(
      [
        '| What | Time | Frames | Build, median | Build, 99 of 100 '
            '| Build, slowest | Raster, median | Processor | Memory after it |',
        '|---|---|---|---|---|---|---|---|---|',
        ..._lines,
      ].join('\n'),
    );
  }

  static String _seconds(Duration time) =>
      '${(time.inMilliseconds / 1000).toStringAsFixed(1)} s';

  static String _middle(List<Duration> sorted) =>
      sorted.isEmpty ? '' : _millis(sorted[sorted.length ~/ 2]);

  static String _late(List<Duration> sorted) =>
      sorted.isEmpty ? '' : _millis(sorted[sorted.length * 99 ~/ 100]);

  static String _millis(Duration time) =>
      '${(time.inMicroseconds / 1000).toStringAsFixed(1)} ms';

  /// What this process has used of the processor. Only Linux and Android tell.
  static Duration? get _processor {
    final file = File('/proc/self/stat');
    if (!file.existsSync()) return null;
    final text = file.readAsStringSync();
    // The name of the program may contain spaces.
    final fields = text.substring(text.lastIndexOf(')') + 2).split(' ');
    return Duration(
      milliseconds: (int.parse(fields[11]) + int.parse(fields[12])) * 10,
    );
  }
}
