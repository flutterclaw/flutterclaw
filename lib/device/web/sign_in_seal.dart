import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:fc_core/fc_core.dart';

/// A file of saved sign-ins: a mark, how long the first box is, and two boxes.
/// The first says when and for which sites, so that a list needs only that one;
/// the second has the sign-ins.
///
/// Each box is a nonce, what it holds in AES-GCM, and the seal over it, the name
/// and which of the two it is. A file under another name does not open.
Future<Uint8List> sealSignIns(
  List<int> key, {
  required String name,
  required JsonMap head,
  required List<int> body,
}) async {
  final first = await _seal(key, utf8.encode(jsonEncode(head)), '$name head');
  final second = await _seal(key, body, '$name body');
  return (BytesBuilder(copy: false)
        ..add(_mark)
        ..add((ByteData(4)..setUint32(0, first.length)).buffer.asUint8List())
        ..add(first)
        ..add(second))
      .takeBytes();
}

/// Throws an exception when it is not from here or the key is another one.
Future<JsonMap> openHead(
  List<int> key,
  Uint8List file, {
  required String name,
}) async => _jsonIn(await _open(key, _partsOf(file).head, '$name head'));

/// As [openHead], with what was saved.
Future<JsonMap> openBody(
  List<int> key,
  Uint8List file, {
  required String name,
}) async => _jsonIn(await _open(key, _partsOf(file).body, '$name body'));

/// How much of a file [openHead] needs, for the [start] of one.
int headEnd(Uint8List start) {
  _checkMark(start);
  final length = ByteData.sublistView(start, _mark.length).getUint32(0);
  return startLength + length;
}

/// So many bytes tell [headEnd].
final int startLength = _mark.length + 4;

/// What version 1 wrote: base64 of 16 bytes to begin with and JSON in AES-CBC,
/// without a seal. With another key it is mostly not even text.
Future<JsonMap> openOldSignIns(List<int> key, String file) async {
  final bytes = base64Decode(file.trim());
  // The cipher has blocks of 16 bytes, and calls anything else our mistake.
  if (bytes.length < 32 || bytes.length % 16 != 0) {
    throw const FormatException('Too short');
  }
  return _jsonIn(
    await AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty).decrypt(
      SecretBox(
        Uint8List.sublistView(bytes, 16),
        nonce: Uint8List.sublistView(bytes, 0, 16),
        mac: Mac.empty,
      ),
      secretKey: SecretKey(key),
    ),
  );
}

List<int> newSealKey() {
  final random = Random.secure();
  return [for (var i = 0; i < 32; i++) random.nextInt(256)];
}

final List<int> _mark = [...ascii.encode('FCSIGNIN'), 1];
final Cipher _cipher = AesGcm.with256bits();

Future<Uint8List> _seal(List<int> key, List<int> content, String what) async =>
    (await _cipher.encrypt(
      content,
      secretKey: SecretKey(key),
      aad: utf8.encode(what),
    )).concatenation();

Future<List<int>> _open(List<int> key, Uint8List box, String what) =>
    _cipher.decrypt(
      SecretBox.fromConcatenation(
        box,
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      ),
      secretKey: SecretKey(key),
      aad: utf8.encode(what),
    );

({Uint8List head, Uint8List body}) _partsOf(Uint8List file) {
  final end = headEnd(file);
  if (end > file.length) throw const FormatException('Too short');
  return (
    head: Uint8List.sublistView(file, startLength, end),
    body: Uint8List.sublistView(file, end),
  );
}

void _checkMark(Uint8List file) {
  if (file.length < startLength) throw const FormatException('Too short');
  for (final (index, byte) in _mark.indexed) {
    if (file[index] != byte) throw const FormatException('Another kind');
  }
}

/// The text of a [FormatException] of the decoder would hold what is in there.
JsonMap _jsonIn(List<int> bytes) =>
    tryDecodeJsonObject(utf8.decode(bytes, allowMalformed: true)) ??
    (throw const FormatException('Not an object'));
