import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'skill_document.dart';

/// The files of a skill taken from an archive, all of them checked.
@immutable
final class SkillPackage {
  const SkillPackage({required this.files, required this.path});

  /// Reads the skill at [path] from [zip]. [path] is relative to the only top
  /// directory, which GitHub adds. Null takes the only skill there is. With a
  /// [name] it is the one in the folder of that name, or the only one there is.
  ///
  /// Nothing is unpacked before the names and sizes of all entries were
  /// checked, and never to disk. Throws a [SkillFormatException].
  factory SkillPackage.fromZip(Uint8List zip, {String? path, String? name}) {
    final List<ArchiveFile> entries;
    try {
      entries = ZipDecoder().decodeBytes(zip).files;
    } on ArchiveException {
      throw const SkillFormatException('The download is not a valid archive.');
    } on FormatException {
      throw const SkillFormatException('The download is not a valid archive.');
    } on RangeError {
      throw const SkillFormatException('The download is not a valid archive.');
    }
    if (entries.length > _maxArchiveEntries) {
      throw const SkillFormatException(
        'The archive has too many files.',
        isTooLarge: true,
      );
    }
    final root = _commonRoot(entries);
    final skillPath = _locate(entries, root, path, name);
    return SkillPackage(
      files: _extract(entries, skillPath),
      path: skillPath.length < root.length
          ? ''
          : skillPath.substring(root.length),
    );
  }

  static const int maxFiles = 200;
  static const int maxFileBytes = 1024 * 1024;
  static const int maxTotalBytes = 5 * 1024 * 1024;
  static const int _maxArchiveEntries = 50000;

  /// Contents by path relative to the skill, `SKILL.md` among them.
  final Map<String, Uint8List> files;

  /// The directory it was in, relative to the only top directory; empty at the
  /// top of the archive.
  final String path;

  String get skillText => utf8.decode(files[_main]!, allowMalformed: true);

  /// SHA-256 over names and contents, independent of their order.
  String get hash => hashOf(files);

  static String hashOf(Map<String, Uint8List> files) {
    final lines = [
      for (final path in files.keys.toList()..sort())
        '${sha256.convert(files[path]!)}  $path',
    ];
    return sha256.convert(utf8.encode(lines.join('\n'))).toString();
  }

  static const String _main = 'SKILL.md';

  /// The directory that holds everything, with a slash, or an empty string.
  static String _commonRoot(List<ArchiveFile> entries) {
    String? root;
    for (final entry in entries) {
      final slash = entry.name.indexOf('/');
      if (slash <= 0) return '';
      final top = entry.name.substring(0, slash + 1);
      if (root != null && root != top) return '';
      root = top;
    }
    return root ?? '';
  }

  /// Directory of the wanted skill inside the archive.
  static String _locate(
    List<ArchiveFile> entries,
    String root,
    String? wanted,
    String? name,
  ) {
    final directories = {
      for (final entry in entries)
        if (entry.isFile &&
            p.posix.basename(entry.name).toLowerCase() == 'skill.md')
          p.posix.dirname(entry.name).replaceFirst(RegExp(r'^\.$'), ''),
    };
    final base = p.posix.joinAll([
      if (root.isNotEmpty) root.substring(0, root.length - 1),
      if (wanted != null && wanted.isNotEmpty) p.posix.normalize(wanted),
    ]);
    if (name == null && directories.contains(base)) return base;
    final called = [
      for (final directory in directories)
        if (name != null && p.posix.basename(directory) == name) directory,
    ];
    final below = [
      if (called.isNotEmpty)
        ...called
      else
        for (final directory in directories)
          if (base.isEmpty ||
              directory == base ||
              p.posix.isWithin(base, directory))
            directory,
    ]..sort();
    return switch (below) {
      [] => throw const SkillFormatException(
        'There is no SKILL.md at that address.',
      ),
      [final only] => only,
      _ => throw SkillFormatException(
        'There are ${below.length} skills at that address. Add the path of '
        'one of them, for example: ${[for (final path in below.take(8)) path.startsWith(root) ? path.substring(root.length) : path].join(', ')}.',
      ),
    };
  }

  static Map<String, Uint8List> _extract(
    List<ArchiveFile> entries,
    String directory,
  ) {
    final prefix = directory.isEmpty ? '' : '$directory/';
    final selected = <String, ArchiveFile>{};
    final spellings = <String>{};
    var total = 0;
    for (final entry in entries) {
      if (!entry.name.startsWith(prefix) || entry.name == prefix) continue;
      final name = entry.name.substring(prefix.length);
      _checkName(name);
      if (entry.isSymbolicLink || entry.isHardLink) {
        throw SkillFormatException('"$name" is a link, which is not allowed.');
      }
      if (!entry.isFile || _isIgnored(name)) continue;
      // Phones do not tell capitals apart, so one file would hide the other.
      if (!spellings.add(name.toLowerCase())) {
        throw SkillFormatException('"$name" is in the archive twice.');
      }
      if (entry.size < 0 || entry.size > maxFileBytes) {
        throw SkillFormatException(
          '"$name" is larger than 1 MB.',
          isTooLarge: true,
        );
      }
      total += entry.size;
      selected[name.toLowerCase() == 'skill.md' ? _main : name] = entry;
      if (selected.length > maxFiles || total > maxTotalBytes) {
        throw const SkillFormatException(
          'The skill is larger than $maxFiles files or 5 MB.',
          isTooLarge: true,
        );
      }
    }
    final files = <String, Uint8List>{};
    for (final MapEntry(key: name, value: entry) in selected.entries) {
      final Uint8List? bytes;
      try {
        // The decoder stops at the size the entry declared.
        bytes = entry.readBytes();
      } on ArchiveException {
        throw SkillFormatException('"$name" is damaged.');
      } on FormatException {
        throw SkillFormatException('"$name" is damaged.');
      }
      if (bytes == null || bytes.length != entry.size) {
        throw SkillFormatException('"$name" is damaged.');
      }
      files[name] = bytes;
    }
    return files;
  }

  static final RegExp _forbidden = RegExp(
    '[\u0000-\u001f\u007f\\\\:\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]',
  );

  static void _checkName(String name) {
    final parts =
        (name.endsWith('/') ? name.substring(0, name.length - 1) : name).split(
          '/',
        );
    if (name.length > 512 ||
        _forbidden.hasMatch(name) ||
        parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const SkillFormatException(
        'The archive contains a file name that is not allowed.',
      );
    }
  }

  /// Leftovers of tools, not part of a skill.
  static bool _isIgnored(String name) =>
      name.split('/').any((part) => part.startsWith('.') || part == '__MACOSX');
}
