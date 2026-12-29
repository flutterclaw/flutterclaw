import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' hide constantTimeEquals, randomBytes;

import '../crypto/primitives.dart';
import '../wire/address.dart';

/// The directory in which version 1 kept its link: `creds.json` and one file
/// for every key and session.
///
/// The files have been on the disk for months and anything may have happened to
/// them, so nothing here throws: what is missing, too large, a link or not what
/// it should be is as if it were not there.
final class Version1Files {
  Version1Files(this.directory);

  static const _maxBytes = 256 * 1024;

  /// The file with the list of numbers grows with every contact.
  static const _maxCredsBytes = 8 * 1024 * 1024;

  /// Version 1 made a file for every device and every member of a group.
  static const _maxFiles = 50000;

  final Directory directory;

  JsonMap? credentials() => _read('creds.json', _maxCredsBytes);

  JsonMap? read(String name) => _read(name, _maxBytes);

  /// The names of all files, sorted.
  List<String> names() {
    final List<FileSystemEntity> entries;
    try {
      entries = directory.listSync(followLinks: false);
    } on FileSystemException {
      return const [];
    }
    final names = [
      for (final entry in entries)
        if (entry is File) entry.uri.pathSegments.last,
    ]..sort();
    return names.length <= _maxFiles ? names : names.sublist(0, _maxFiles);
  }

  JsonMap? _read(String name, int maxBytes) {
    final path = '${directory.path}/$name';
    try {
      // Reading a pipe would wait for ever, and a link leads anywhere.
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final file = File(path);
      if (file.lengthSync() > maxBytes) return null;
      return tryDecodeJsonObject(utf8.decode(file.readAsBytesSync()));
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// The bytes that [value] has in base64, when they are as many as [length].
Uint8List? bytesOf(Object? value, {int? length}) {
  if (value is! String || value.isEmpty) return null;
  try {
    final bytes = base64.decode(value);
    return length == null || bytes.length == length ? bytes : null;
  } on FormatException {
    return null;
  }
}

/// A public key, with or without the byte for its type in front.
Uint8List? publicKeyOf(Object? value) {
  final bytes = bytesOf(value);
  if (bytes == null) return null;
  try {
    return fromSignalKey(bytes);
  } on CryptoFailure {
    return null;
  }
}

/// A key pair as version 1 wrote it, `{"private": …, "public": …}`. Null when
/// the two do not belong together.
CurveKeyPair? keyPairOf(JsonMap? json) {
  final secret = bytesOf(json?['private'], length: 32);
  if (secret == null) return null;
  final pair = CurveKeyPair.fromPrivate(secret);
  final stored = publicKeyOf(json?['public']);
  return stored == null || constantTimeEquals(stored, pair.publicKey)
      ? pair
      : null;
}

/// The address in the name of a file, where version 1 put `_` for every `@` and
/// `.`, such as `34600000000_s_whatsapp_net` or `1234_7_hosted_lid`.
WaAddress? addressOfName(String text) {
  final match = _address.firstMatch(text);
  if (match == null) return null;
  final device = int.parse(match[2] ?? '0');
  if (device > WaAddress.maxDevice) return null;
  return WaAddress(
    match[1]!,
    domain: switch (match[3]) {
      'lid' => WaDomain.lid,
      'hosted' => WaDomain.hosted,
      'hosted_lid' => WaDomain.hostedLid,
      _ => WaDomain.phone,
    },
    device: device,
  );
}

final _address = RegExp(
  r'^([0-9]{1,32})(?:_([0-9]{1,5}))?_(s_whatsapp_net|lid|hosted|hosted_lid|c_us)$',
);
