import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show ChatFile, LocalFile;
import 'package:fc_native/fc_native.dart' show NativeFile;
import 'package:logging/logging.dart';

import '../../device/camera/temp_files.dart';
import '../../device/outside/handed_files.dart';

final Logger _log = Logger('app.launch');

/// Takes over the copies that the system part of the app made of what another
/// app has shared. It leaves them to us, so they are moved to where files are
/// cleared away after a while. One that is gone is left out.
Future<List<ChatFile>> takeShared(
  List<NativeFile> shared,
  TemporaryFiles files,
) async {
  final taken = <ChatFile>[];
  for (final file in shared) {
    try {
      final path = await files.adopt(file.path, file.name);
      // Where it had to be copied, the first one is still there.
      final first = File(file.path);
      if (first.existsSync()) await first.delete();
      taken.add(
        LocalFile(
          // Every file has a directory of its own, so the path names the bytes.
          id: path,
          name: file.name,
          mimeType: file.mimeType,
          path: path,
          size: await File(path).length(),
          read: (path) => File(path).openRead(),
        ),
      );
    } on FileSystemException catch (error) {
      _log.warning('A shared file is lost: ${error.osError?.errorCode}');
    }
  }
  return taken;
}
