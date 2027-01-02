import 'dart:io';

import 'package:path/path.dart' as p;

import '../../api/data.dart';

final RegExp _damaged = RegExp(r'^state\.db\.damaged-(\d{1,15})$');

/// The latest database below [home] that was set aside. A log alone does not
/// count.
DamagedCopy? latestDamagedCopy(String home) {
  DamagedCopy? latest;
  for (final entry in Directory(home).listSync(followLinks: false)) {
    final match = _damaged.firstMatch(p.basename(entry.path));
    if (match == null || entry is! File) continue;
    final at = DateTime.fromMillisecondsSinceEpoch(
      int.parse(match[1]!),
      isUtc: true,
    );
    if (latest == null || at.isAfter(latest.at)) {
      latest = DamagedCopy(path: entry.path, at: at);
    }
  }
  return latest;
}
