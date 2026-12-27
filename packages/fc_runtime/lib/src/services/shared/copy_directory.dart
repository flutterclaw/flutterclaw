import 'dart:io';

import 'package:path/path.dart' as p;

/// Copies the regular files below [from] to [to]. Links are left out, because
/// they could point anywhere.
void copyDirectory(String from, String to) {
  final source = Directory(from);
  if (!source.existsSync()) return;
  Directory(to).createSync(recursive: true);
  for (final entry in source.listSync(followLinks: false)) {
    final target = p.join(to, p.basename(entry.path));
    switch (entry) {
      case final File file:
        file.copySync(target);
      case final Directory directory:
        copyDirectory(directory.path, target);
      default:
        break;
    }
  }
}
