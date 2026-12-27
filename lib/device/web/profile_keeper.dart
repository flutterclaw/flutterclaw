import 'dart:io';

import 'package:path/path.dart' as p;

/// Remembers whose cookies the browser of the system holds.
///
/// It has one store for the whole app, and the plugin cannot give pages another
/// one that goes through the proxy. So the store belongs to one profile at a
/// time and is emptied before the next one gets it.
final class ProfileKeeper {
  ProfileKeeper(this._directory);

  final Future<String> Function() _directory;

  /// Null when nothing is stored. An unreadable note counts as a stranger's.
  Future<String?> owner() async {
    final file = await _file();
    try {
      return await file.readAsString();
    } on PathNotFoundException {
      return null;
    } on Exception {
      return '';
    }
  }

  Future<void> hand(String? profile) async {
    final file = await _file();
    if (profile == null) {
      if (file.existsSync()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(profile, flush: true);
  }

  Future<File> _file() async =>
      File(p.join(await _directory(), 'browser', 'owner'));
}
