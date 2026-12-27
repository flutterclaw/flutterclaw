import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:timezone/timezone.dart' as tz;

import 'tzif.dart';

final Logger _log = Logger('fc.zones');

/// The time zones of the operating system, which gets new rules without an
/// update of the app.
abstract interface class SystemZones {
  /// The newest of the places where this system may have them, or null when it
  /// has none that can be read.
  static SystemZones? find() {
    final places = Platform.isAndroid
        ? const [
            // Android 10 and later get it from Google Play, older ones only
            // with a new version of the system.
            '/apex/com.android.tzdata/etc/tz/versioned/8/tzdata',
            '/apex/com.android.tzdata/etc/tz/tzdata',
            '/system/usr/share/zoneinfo/tzdata',
          ].map(AndroidZones.tryOpen)
        : const [
            '/var/db/timezone/zoneinfo',
            '/usr/share/zoneinfo',
          ].map(ZoneDirectory.tryOpen);
    SystemZones? newest;
    for (final place in places.nonNulls) {
      if (newest == null || place.version.compareTo(newest.version) > 0) {
        newest = place;
      }
    }
    return newest;
  }

  /// Release of the IANA database, such as `2026e`. Sorts by age.
  String get version;

  /// Null when there is no such zone or it cannot be read.
  tz.Location? read(String name);
}

/// Letters, digits and single slashes: a name becomes part of a path.
final RegExp _zoneName = RegExp(r'^[A-Za-z][\w+-]*(?:/[A-Za-z][\w+-]*){0,2}$');
final RegExp _release = RegExp(r'\d{4}[a-z]+');

/// One file for each zone, as on iOS, macOS and Linux.
@visibleForTesting
final class ZoneDirectory implements SystemZones {
  ZoneDirectory._(this._path, this.version);

  static ZoneDirectory? tryOpen(String path) {
    // Apple and the BSDs have the first file, Linux one of the others.
    for (final name in const ['+VERSION', '+VERSION+', 'tzdata.zi']) {
      final file = File('$path/$name');
      if (!file.existsSync()) continue;
      final start = _attempt(() => _readPart(file, 0, 64));
      final version = start == null
          ? null
          : _release.stringMatch(latin1.decode(start));
      if (version != null) return ZoneDirectory._(path, version);
    }
    return null;
  }

  final String _path;

  @override
  final String version;

  @override
  tz.Location? read(String name) {
    // Linux has two more sets of all zones under these names. One of them
    // counts leap seconds.
    if (!_zoneName.hasMatch(name) ||
        name.startsWith(RegExp('(?:right|posix)/'))) {
      return null;
    }
    final file = File('$_path/$name');
    if (!file.existsSync()) return null;
    return _attempt(() => readTzif(name, file.readAsBytesSync()));
  }
}

/// All zones in one file with an index, as on Android.
@visibleForTesting
final class AndroidZones implements SystemZones {
  AndroidZones._(this._file, this.version, this._index);

  static const int _headerLength = 24;
  static const int _nameLength = 40;
  static const int _entryLength = 52;

  static AndroidZones? tryOpen(String path) {
    final file = File(path);
    if (!file.existsSync()) return null;
    return _attempt(() {
      final header = _readPart(file, 0, _headerLength);
      final title = latin1.decode(Uint8List.sublistView(header, 0, 12));
      final version = _release.stringMatch(title);
      if (!title.startsWith('tzdata') || version == null) {
        throw const FormatException('Unknown header');
      }
      final numbers = ByteData.sublistView(header);
      final indexStart = numbers.getUint32(12);
      final dataStart = numbers.getUint32(16);
      final index = _readPart(file, indexStart, dataStart - indexStart);
      final entries = ByteData.sublistView(index);
      return AndroidZones._(file, version, {
        for (var at = 0; at + _entryLength <= index.length; at += _entryLength)
          latin1
              .decode(Uint8List.sublistView(index, at, at + _nameLength))
              .split('\x00')
              .first: (
            start: dataStart + entries.getUint32(at + _nameLength),
            length: entries.getUint32(at + _nameLength + 4),
          ),
      });
    });
  }

  final File _file;

  @override
  final String version;
  final Map<String, ({int start, int length})> _index;

  @override
  tz.Location? read(String name) {
    final entry = _index[name];
    return entry == null
        ? null
        : _attempt(
            () => readTzif(name, _readPart(_file, entry.start, entry.length)),
          );
  }
}

Uint8List _readPart(File file, int start, int length) {
  final open = file.openSync();
  try {
    open.setPositionSync(start);
    return open.readSync(length);
  } finally {
    open.closeSync();
  }
}

/// Whatever is wrong with the files of the system, the app has its own.
T? _attempt<T>(T Function() read) {
  try {
    return read();
  } on Exception catch (error) {
    _log.warning('Cannot use the time zones of the system: $error');
    return null;
  } on RangeError catch (error) {
    _log.warning('The time zones of the system are damaged: $error');
    return null;
  }
}
