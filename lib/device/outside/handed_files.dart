import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../camera/temp_files.dart';

extension HandedFiles on TemporaryFiles {
  Future<String> write(Uint8List bytes, String name) async {
    final path = await reserve(plainName(name));
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  /// Takes over a file that a plugin made, which would delete it on its own
  /// terms or never.
  Future<String> adopt(String path, String name) async {
    final target = await reserve(plainName(name));
    final file = File(path);
    try {
      await file.rename(target);
    } on FileSystemException {
      // On another file system, or not ours to move.
      await file.copy(target);
    }
    return target;
  }

  /// A copy of a file, whatever happens to that one from now on. Fails for
  /// anything but a plain file, and when it was exchanged meanwhile.
  Future<String> copyOf(String path, String name) async {
    final before = await _realPath(path);
    final target = await reserve(plainName(name));
    await File(before).copy(target);
    if (await _realPath(path) != before) {
      await discard(target);
      throw FileSystemException('It changed while it was copied', path);
    }
    return target;
  }

  static Future<String> _realPath(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type != FileSystemEntityType.file) {
      throw FileSystemException('Not a file', path);
    }
    return File(path).resolveSymbolicLinks();
  }
}

final RegExp _unwelcome = RegExp(
  '[\u0000-\u001f\u007f:*?"<>|\u200e\u200f\u202a-\u202e\u2066-\u2069]',
);

/// [name] without anything that could lead out of a directory, hide the file,
/// disguise its type or be too long for the file system.
String plainName(String name) {
  final plain = name
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(_unwelcome, '_')
      .replaceFirst(RegExp('^[. ]+'), '')
      .trim();
  if (plain.isEmpty) return 'file';
  // 255 bytes are allowed, and a letter can take four.
  if (plain.length <= 60) return plain;
  final ending = p.extension(plain);
  final kept = ending.length > 12 ? '' : ending;
  return '${plain.substring(0, 60 - kept.length)}$kept';
}
