/// Reads what Android counts about an app. The texts come from `adb shell`, on
/// an emulator that lets `root` look.
library;

/// What an app has done since the counting began.
final class Effort {
  const Effort({
    required this.processor,
    required this.wakeUps,
    required this.written,
  });

  /// From the lines of `/proc/<pid>/stat`, `/proc/<pid>/io` and
  /// `/proc/<pid>/task/<tid>/status` of all its processes, one after the other.
  factory Effort.read(String text) {
    var ticks = 0;
    var written = 0;
    final wakeUps = <String, int>{};
    var thread = '';
    for (final line in text.split('\n').map((line) => line.trim())) {
      if (_stat.firstMatch(line) case final match?) {
        ticks += int.parse(match[1]!) + int.parse(match[2]!);
      } else if (line.startsWith('write_bytes:')) {
        written += int.parse(line.substring(12).trim());
      } else if (line.startsWith('Name:')) {
        thread = line.substring(5).trim();
      } else if (line.startsWith('voluntary_ctxt_switches:')) {
        final count = int.parse(line.substring(24).trim());
        wakeUps[thread] = (wakeUps[thread] ?? 0) + count;
      }
    }
    return Effort(
      // The system counts in hundredths of a second.
      processor: Duration(milliseconds: ticks * 10),
      wakeUps: wakeUps,
      written: written,
    );
  }

  /// `pid (name) state` and ten numbers come before the time of the program
  /// itself and that of the system for it. The name can have spaces.
  static final _stat = RegExp(r'^\d+ \(.*\) \S(?: -?\d+){10} (\d+) (\d+) ');

  final Duration processor;

  /// How often each kind of thread went to sleep, which is how often it had
  /// been woken.
  final Map<String, int> wakeUps;

  /// Bytes that went to the storage.
  final int written;

  int get allWakeUps => wakeUps.values.fold(0, (sum, count) => sum + count);

  /// What was done after [before]. A thread that has ended meanwhile is left
  /// out.
  Effort since(Effort before) => Effort(
    processor: processor - before.processor,
    wakeUps: {
      for (final MapEntry(key: thread, value: count) in wakeUps.entries)
        if (count > (before.wakeUps[thread] ?? 0))
          thread: count - (before.wakeUps[thread] ?? 0),
    },
    written: written - before.written,
  );
}

/// What the battery statistics hold against an app.
final class Burden {
  const Burden({
    required this.awake,
    required this.locks,
    required this.alarms,
    required this.jobs,
    required this.packets,
  });

  /// From `dumpsys batterystats --checkin`, for the app with the number [uid].
  /// Each line is `9,<uid>,l,<kind>,<values>`.
  factory Burden.read(String text, int uid) {
    var awake = 0;
    final locks = <String>[];
    var alarms = 0;
    var jobs = 0;
    var packets = 0;
    for (final line in text.split('\n')) {
      final values = line.trim().split(',');
      if (values.length < 6 || values[1] != '$uid' || values[2] != 'l') {
        continue;
      }
      switch (values[3]) {
        // The time a lock kept the processor awake stands before a `p`.
        case 'wl':
          final partial = values.indexOf('p', 5);
          if (partial < 0) continue;
          final time = int.tryParse(values[partial - 1]) ?? 0;
          if (time > 0) locks.add('${values[4]} ($time ms)');
          awake += time;
        case 'wua':
          alarms += int.tryParse(values.last) ?? 0;
        case 'jb':
          jobs += int.tryParse(values[6]) ?? 0;
        // Bytes of the mobile network and the Wi-Fi, then the packets.
        case 'nt':
          for (final count in values.skip(8).take(4)) {
            packets += int.tryParse(count) ?? 0;
          }
      }
    }
    return Burden(
      awake: Duration(milliseconds: awake),
      locks: locks,
      alarms: alarms,
      jobs: jobs,
      packets: packets,
    );
  }

  /// How long wake locks of the app kept the processor awake.
  final Duration awake;
  final List<String> locks;

  /// Those that wake the phone.
  final int alarms;
  final int jobs;
  final int packets;
}

/// How many pictures of the app [uid] were shown, from
/// `dumpsys SurfaceFlinger --timestats -dump`. Null when the system has not
/// counted them.
int? readFrames(String text, int uid) {
  if (!text.contains('statsStart')) return null;
  var frames = 0;
  var isOurs = false;
  for (final line in text.split('\n').map((line) => line.trim())) {
    if (line.startsWith('uid = ')) {
      isOurs = line == 'uid = $uid';
    } else if (isOurs && line.startsWith('totalFrames = ')) {
      frames += int.parse(line.substring(14));
    }
  }
  return frames;
}

/// The parts of `dumpsys meminfo <app>` in kilobytes, with `Total` first.
Map<String, int> readMemory(String text) {
  int? of(String name) {
    final match = RegExp('^\\s*$name:\\s+(\\d+)', multiLine: true);
    return int.tryParse(match.firstMatch(text)?[1] ?? '');
  }

  return {
    'Total': ?of('TOTAL PSS'),
    'Native heap': ?of('Native Heap'),
    'Java heap': ?of('Java Heap'),
    'Code': ?of('Code'),
    'Graphics': ?of('Graphics'),
    'Stacks': ?of('Stack'),
    'Other': ?of('Private Other'),
  };
}

/// How long `am start -W` waited for the first picture. Null when it says
/// nothing about it, or when the process was there already.
Duration? readStart(String text) {
  if (!text.contains('LaunchState: COLD')) return null;
  final match = RegExp(r'TotalTime: (\d+)').firstMatch(text);
  return match == null ? null : Duration(milliseconds: int.parse(match[1]!));
}
