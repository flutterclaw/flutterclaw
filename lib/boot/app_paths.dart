import 'dart:io';

import 'package:fc_client/fc_client.dart' show ClientPaths;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../device/web/kept_sign_ins.dart' show KeptSignIns;
import '../local/node/phone_files.dart';

/// Where everything of the app is kept.
final class AppPaths {
  const AppPaths({
    required this.support,
    required this.documents,
    required this.cache,
    required this.temporary,
  });

  static Future<AppPaths> ofSystem() async {
    final [support, documents, cache, temporary] = await Future.wait([
      getApplicationSupportDirectory(),
      getApplicationDocumentsDirectory(),
      getApplicationCacheDirectory(),
      getTemporaryDirectory(),
    ]);
    return AppPaths(
      support: support.path,
      documents: documents.path,
      cache: cache.path,
      temporary: temporary.path,
    );
  }

  /// Private to the app. Survives everything but its removal.
  final String support;

  /// Where version 1 kept its data. On iOS the user sees it in *Files*.
  final String documents;

  /// The system may empty these two at any time.
  final String cache;
  final String temporary;

  File get preferences => File(p.join(support, 'preferences.json'));

  /// Remembers starts that ended too soon.
  File get starts => File(p.join(support, 'starts.json'));

  String get lending => p.join(support, 'lending.db');

  /// Files that agents on other machines leave in the sandbox of this phone.
  String get borrowed => p.join(support, 'borrowed');

  /// What somebody shared with the app before it had an agent.
  Directory get shared => Directory(p.join(support, 'shared'));

  /// Pictures from the web that answers show.
  Directory get webPictures => Directory(p.join(cache, 'pictures'));

  /// Saved sign-ins of the browser, encrypted.
  Directory get signIns => Directory(p.join(support, KeptSignIns.folder));

  /// What TinyASR needs to know a language, while it is on.
  Directory get tinyAsr => Directory(p.join(support, 'tinyasr'));

  /// The language models that the user has downloaded. The name is known to the
  /// native side, which keeps them out of the backup.
  Directory get openModels => Directory(p.join(support, 'open_models'));

  String get oldVersion => p.join(documents, 'flutterclaw');

  /// The Linux of version 1 on Android. The native side deletes it when it has
  /// installed the new one.
  Directory get oldLinux => Directory(p.join(support, 'sandbox', 'rootfs'));

  PhoneFiles get phone => PhoneFiles(
    home: p.join(support, 'flutterclaw'),
    cache: p.join(cache, 'agents'),
    exports: p.join(cache, 'exports'),
  );

  ClientPaths get client => ClientPaths(
    directory: p.join(support, 'client'),
    passing: {temporary, cache}.toList(),
  );
}
