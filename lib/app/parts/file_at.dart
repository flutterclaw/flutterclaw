import 'dart:io';

import 'package:fc_client/fc_client.dart' show LocalFile;

/// A damaged database with what belongs to it. What was stored last may only be in
/// the log beside it.
List<String> damagedFiles(String path) => [
  for (final file in [path, '$path-wal'])
    if (File(file).existsSync()) file,
];

/// A file of this app, to be shared or saved somewhere else.
LocalFile fileAt(String path) {
  final size = File(path).statSync().size;
  return LocalFile(
    id: path,
    name: path.split('/').last,
    mimeType: 'application/octet-stream',
    path: path,
    size: size < 0 ? 0 : size,
    read: (path) => File(path).openRead(),
  );
}
