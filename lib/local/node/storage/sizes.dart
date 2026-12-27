import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../api/storage.dart';
import '../phone_files.dart';
import 'trash.dart' show trashName;

/// Counts in an isolate of its own, because there can be thousands of files.
///
/// [old] is the directory of version 1, and [isOldWaiting] whether nothing of it
/// has been moved in.
Future<StorageFacts> measureStorage(
  PhoneFiles files, {
  required String old,
  required int linux,
  required bool isOldWaiting,
}) => Isolate.run(
  _measuring(files, old, linux, isOldWaiting: isOldWaiting),
  debugName: 'sizes',
);

StorageFacts Function() _measuring(
  PhoneFiles files,
  String old,
  int linux, {
  required bool isOldWaiting,
}) => () {
  var chats = 0;
  var media = 0;
  var other = 0;
  var trash = 0;
  _visit(files.home, (path, bytes) {
    final parts = p.split(p.relative(path, from: files.home));
    if (parts.contains(trashName)) {
      trash += bytes;
    } else if (parts.first.startsWith('state.db')) {
      chats += bytes;
    } else if (parts.first == 'media') {
      media += bytes;
    } else {
      other += bytes;
    }
  });
  int? before;
  if (Directory(old).existsSync()) {
    var bytes = 0;
    _visit(old, (_, size) => bytes += size);
    before = bytes;
  }
  return StorageFacts(
    chats: chats,
    files: other,
    media: media,
    linux: linux,
    trash: trash,
    oldVersion: before,
    isOldVersionWaiting: isOldWaiting,
  );
};

/// Things come and go while they are counted, so whatever cannot be read is not
/// counted. Links are not followed.
void _visit(String directory, void Function(String path, int bytes) onFile) {
  final List<FileSystemEntity> entries;
  try {
    entries = Directory(directory).listSync(followLinks: false);
  } on FileSystemException {
    return;
  }
  for (final entry in entries) {
    if (entry is Directory) {
      _visit(entry.path, onFile);
    } else if (entry is File) {
      final stat = entry.statSync();
      if (stat.type == FileSystemEntityType.file) onFile(entry.path, stat.size);
    }
  }
}
