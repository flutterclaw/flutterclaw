/// Measures how fast the app starts on an Android emulator, and what it costs
/// while nobody uses it. `scripts/ci/android-quiet.sh` brings it into each state.
///
///     dart run test/devices/quiet.dart watch <directory> <seconds> <name of the state>
///     dart run test/devices/quiet.dart start <directory>
///     dart run test/devices/quiet.dart report <directory>
///
/// Milliseconds of an emulator say little about a phone. How often something
/// happens is the same on both: a thread that wakes up, a picture that is drawn,
/// an alarm, a lock, a packet, a write.
library;

import 'dart:convert';
import 'dart:io';

import 'quiet_readings.dart';

const _app = 'ai.flutterclaw.flutterclaw';

/// In a minute in which nothing happens. Far above what is normal, because a
/// machine that is shared makes every number a little larger.
const _budget = (processor: 600, frames: 5, awake: 1000);

Future<void> main(List<String> arguments) async {
  switch (arguments) {
    case ['watch', final directory, final seconds, final name]:
      await _watch(Directory(directory), int.parse(seconds), name);
    case ['start', final directory]:
      await _start(Directory(directory));
    case ['report', final directory]:
      exitCode = _report(Directory(directory)) ? 0 : 1;
    default:
      stderr.writeln('usage: quiet.dart watch|start|report <directory> …');
      exitCode = 2;
  }
}

// Looking

Future<String> _shell(String command) async {
  final result = await Process.run('adb', ['shell', command]);
  return result.stdout as String;
}

Future<int> _uid() async {
  final text = await _shell('pm list packages -U $_app');
  final match = RegExp('package:$_app uid:(\\d+)').firstMatch(text);
  return int.parse(match![1]!);
}

/// The programs of the sandbox belong to the app as well.
Future<Effort> _effort(int uid) async => Effort.read(
  await _shell(
    'for p in \$(pgrep -u $uid); do cat /proc/\$p/stat /proc/\$p/io; '
    'grep -hE "^(Name|voluntary_ctxt_switches):" /proc/\$p/task/*/status; done',
  ),
);

/// Lets [seconds] pass in which nobody touches the phone.
Future<void> _watch(Directory directory, int seconds, String name) async {
  final uid = await _uid();
  await _shell('dumpsys SurfaceFlinger --timestats -enable');
  await _shell('dumpsys batterystats --reset');
  await _shell('dumpsys SurfaceFlinger --timestats -clear');
  final before = await _effort(uid);
  final clock = Stopwatch()..start();
  await Future<void>.delayed(Duration(seconds: seconds));
  final effort = (await _effort(uid)).since(before);
  final lasted = clock.elapsed;
  final frames = await _shell('dumpsys SurfaceFlinger --timestats -dump');
  final battery = await _shell('dumpsys batterystats --checkin');
  final burden = Burden.read(battery, uid);
  final file = name.toLowerCase().replaceAll(RegExp('[^a-z]+'), '-');
  File('${directory.path}/$file-frames.txt').writeAsStringSync(frames);
  File('${directory.path}/$file-battery.txt').writeAsStringSync(
    battery.split('\n').where((line) => line.contains(',$uid,')).join('\n'),
  );
  _note(directory, {
    'state': name,
    'seconds': lasted.inMilliseconds / 1000,
    'processor': effort.processor.inMilliseconds,
    'wakeUps': effort.allWakeUps,
    'threads': _most(effort.wakeUps),
    'frames': readFrames(frames, uid),
    'written': effort.written,
    'packets': burden.packets,
    'awake': burden.awake.inMilliseconds,
    'locks': burden.locks,
    'alarms': burden.alarms,
    'jobs': burden.jobs,
  });
}

/// The threads that woke up most.
List<String> _most(Map<String, int> wakeUps) {
  final sorted = wakeUps.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    for (final MapEntry(key: name, value: count) in sorted.take(6))
      '$name $count',
  ];
}

/// Five starts of an app that is not in the memory, and what it takes there.
Future<void> _start(Directory directory) async {
  final times = <int>[];
  for (var i = 0; i < 5; i++) {
    await _shell('am force-stop $_app');
    await Future<void>.delayed(const Duration(seconds: 3));
    final time = readStart(await _shell('am start -W -n $_app/.MainActivity'));
    if (time != null) times.add(time.inMilliseconds);
    await Future<void>.delayed(const Duration(seconds: 5));
  }
  final memory = readMemory(await _shell('dumpsys meminfo $_app'));
  _note(directory, {'starts': times..sort(), 'memory': memory});
}

void _note(Directory directory, Map<String, Object?> what) {
  stdout.writeln(what);
  File('${directory.path}/quiet.jsonl')
      .writeAsStringSync('${jsonEncode(what)}\n', mode: FileMode.append);
}

// Telling

/// Writes `quiet.md`. False when something is far beyond what is normal.
bool _report(Directory directory) {
  final notes = [
    for (final line in File('${directory.path}/quiet.jsonl').readAsLinesSync())
      jsonDecode(line) as Map<String, Object?>,
  ];
  final states = notes.where((note) => note.containsKey('state')).toList();
  final problems = <String>[];
  final text = StringBuffer()
    ..writeln('## While nobody uses it')
    ..writeln()
    ..writeln(
      '| | Processor | Threads woken | Pictures | Written | Packets '
      '| Kept awake | Alarms | Jobs |',
    )
    ..writeln('|---|---|---|---|---|---|---|---|---|');
  for (final state in states) {
    text.writeln(
      '| ${state['state']}, ${_seconds(state)} s '
      '| ${state['processor']} ms | ${state['wakeUps']} '
      '| ${state['frames'] ?? 'unknown'} | ${_kilobytes(state['written'])} '
      '| ${state['packets']} | ${state['awake']} ms | ${state['alarms']} '
      '| ${state['jobs']} |',
    );
    problems.addAll(_beyond(state));
  }
  text
    ..writeln()
    ..writeln('What woke up most, and what kept the phone awake:')
    ..writeln();
  for (final state in states) {
    final what = [
      ...state['threads']! as List<Object?>,
      ...state['locks']! as List<Object?>,
    ];
    text.writeln('- ${state['state']}: ${what.join(', ')}');
  }
  for (final note in notes.where((note) => note.containsKey('starts'))) {
    final starts = (note['starts']! as List<Object?>).cast<int>();
    final memory = note['memory']! as Map<String, Object?>;
    if (starts.isEmpty) continue;
    text
      ..writeln()
      ..writeln('## Start')
      ..writeln()
      ..writeln(
        'Until the first picture: ${starts[starts.length ~/ 2]} ms, the middle '
        'of ${starts.length} cold starts (${starts.first} to ${starts.last}).',
      )
      ..writeln()
      ..writeln(
        'Memory: ${[for (final MapEntry(:key, :value) in memory.entries) '$key ${(value! as int) ~/ 1024} MB'].join(', ')}.',
      );
  }
  for (final problem in problems) {
    text
      ..writeln()
      ..writeln('**$problem**');
  }
  File('${directory.path}/quiet.md').writeAsStringSync('$text');
  stdout.write(text);
  return problems.isEmpty;
}

String _seconds(Map<String, Object?> state) =>
    (state['seconds']! as num).toStringAsFixed(0);

String _kilobytes(Object? bytes) => '${((bytes! as int) / 1024).ceil()} KB';

/// What cannot be explained by a busy machine.
Iterable<String> _beyond(Map<String, Object?> state) sync* {
  final name = state['state']! as String;
  // An answer that is being written is work.
  if (name.contains('written')) return;
  final minutes = (state['seconds']! as num) / 60;
  double each(String what) => ((state[what] ?? 0) as num) / minutes;
  if (each('processor') > _budget.processor) {
    yield '$name: ${each('processor').round()} ms of the processor a minute';
  }
  if (each('frames') > _budget.frames) {
    yield '$name: ${each('frames').round()} pictures a minute';
  }
  if (each('awake') > _budget.awake) {
    yield '$name: kept awake for ${each('awake').round()} ms a minute';
  }
}
