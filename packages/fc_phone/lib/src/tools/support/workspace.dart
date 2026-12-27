import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../phone/pictures.dart';
import 'tool_error.dart';

/// The workspace of a call. Nothing outside it is read or written, not even
/// through a symbolic link.
final class WorkspaceFolder {
  WorkspaceFolder(this.root);

  /// Absolute path of the workspace.
  final String root;

  String get _realRoot {
    try {
      final directory = Directory(root);
      if (!directory.existsSync()) directory.createSync(recursive: true);
      return directory.resolveSymbolicLinksSync();
    } on FileSystemException {
      throw const PhoneToolError('The workspace is not available.');
    }
  }

  /// [absolute] as the model names it: from the root of the workspace, with
  /// forward slashes.
  String relative(String absolute) =>
      p.posix.relative(absolute, from: _realRoot);

  /// The real path of the file [path] names, which must exist and be a regular
  /// file in the workspace.
  String existingFile(String path) {
    final real = _realRoot;
    if (path.isEmpty || path.length > 1024 || path.contains('\u0000')) {
      throw const PhoneToolError('That is not a path of a file.');
    }
    var logical = p.posix.normalize(p.posix.join(real, path));
    final lexicalRoot = p.posix.normalize(p.posix.absolute(root));
    if (p.posix.isWithin(lexicalRoot, logical)) {
      logical = p.posix.join(
        real,
        p.posix.relative(logical, from: lexicalRoot),
      );
    }
    final outside = PhoneToolError(
      '"$path" is outside the workspace. Only files in the workspace can be '
      'used.',
    );
    if (!p.posix.isWithin(real, logical)) throw outside;
    final String resolved;
    try {
      resolved = File(logical).resolveSymbolicLinksSync();
    } on FileSystemException {
      throw PhoneToolError('There is no file "$path" in the workspace.');
    }
    if (!p.posix.isWithin(real, resolved)) throw outside;
    if (FileSystemEntity.typeSync(resolved) != FileSystemEntityType.file) {
      throw PhoneToolError('"$path" is not a file.');
    }
    return resolved;
  }

  /// A new, empty file in [folder] with a name close to [name].
  String reserve(String folder, String name) {
    final directory = this.folder(folder);
    final safe = safeName(name);
    final dot = safe.lastIndexOf('.');
    final stem = dot > 0 ? safe.substring(0, dot) : safe;
    final ending = dot > 0 ? safe.substring(dot) : '';
    for (var number = 1; number <= 10000; number++) {
      final candidate = p.posix.join(
        directory,
        number == 1 ? safe : '$stem-$number$ending',
      );
      if (FileSystemEntity.typeSync(candidate, followLinks: false) !=
          FileSystemEntityType.notFound) {
        continue;
      }
      try {
        File(candidate).createSync(exclusive: true);
        return candidate;
      } on FileSystemException {
        throw const PhoneToolError('A file could not be saved.');
      }
    }
    throw PhoneToolError('There are too many files named "$safe" in $folder.');
  }

  /// Moves a temporary file of the phone into [folder] and returns where it is.
  /// The temporary file is gone afterwards, also when this fails.
  String keep(PhoneFile file, {required String folder, required String name}) {
    final source = File(file.path);
    try {
      final target = reserve(folder, name);
      try {
        source.renameSync(target);
      } on FileSystemException {
        // Across file systems a rename is not possible.
        source.copySync(target);
      }
      return target;
    } on FileSystemException {
      throw const PhoneToolError('A file could not be saved.');
    } finally {
      discard(file);
    }
  }

  /// Deletes a temporary file of the phone that nobody is going to use.
  static void discard(PhoneFile file) {
    try {
      final source = File(file.path);
      if (source.existsSync()) source.deleteSync();
    } on FileSystemException {
      // It is in a temporary directory, which the system empties.
    }
  }

  /// The real path of [folder], which is created. Ask before the user is asked
  /// for files, so that a wrong name costs them nothing.
  String folder(String folder) {
    final real = _realRoot;
    var current = real;
    final parts = p.posix.split(p.posix.normalize(folder));
    if (parts.length > 8 || p.posix.isAbsolute(folder)) {
      throw const PhoneToolError('That folder is outside the workspace.');
    }
    for (final part in parts) {
      if (part == '.') continue;
      if (part == '..' || safeName(part) != part) {
        throw PhoneToolError('"$folder" cannot be the name of a folder.');
      }
      current = p.posix.join(current, part);
      // Checked part by part, so that a link leads nowhere else.
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        try {
          Directory(current).createSync();
        } on FileSystemException {
          throw const PhoneToolError('A folder could not be created.');
        }
      } else if (type != FileSystemEntityType.directory) {
        throw PhoneToolError('"$folder" is not a folder of the workspace.');
      }
    }
    return current;
  }

  /// File systems allow 255 bytes, and a number may be added to a name.
  static const int _maxNameBytes = 200;

  /// A file name from whatever a stranger called a file: no directories, no
  /// hidden or control characters, and not too long.
  static String safeName(String name) {
    var safe = name
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(
          RegExp(
            '[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e'
            '\u2060-\u2069\ufeff<>:"|?*]',
          ),
          '',
        )
        .trim();
    while (safe.startsWith('.')) {
      safe = safe.substring(1);
    }
    if (utf8.encode(safe).length > _maxNameBytes) {
      final dot = safe.lastIndexOf('.');
      final ending = dot > 0 && safe.length - dot <= 10
          ? safe.substring(dot)
          : '';
      final room = _maxNameBytes - utf8.encode(ending).length;
      final kept = StringBuffer();
      var bytes = 0;
      // By whole characters, so that no half of one is left behind.
      for (final rune in safe.substring(0, safe.length - ending.length).runes) {
        final character = String.fromCharCode(rune);
        bytes += utf8.encode(character).length;
        if (bytes > room) break;
        kept.write(character);
      }
      safe = '$kept$ending';
    }
    return safe.isEmpty ? 'file' : safe;
  }
}
