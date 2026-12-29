import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' hide constantTimeEquals, randomBytes;
import 'package:logging/logging.dart';

import '../api/messages.dart';
import '../crypto/primitives.dart';
import '../people/slices.dart';
import '../proto/message_media.dart';
import 'media_hosts.dart';
import 'media_keys.dart';
import 'media_net.dart';
import 'running_hash.dart';

final Logger _log = Logger('fc.whatsapp.media');

/// How many bytes are encrypted without letting anything else run.
const int _atOnce = 256 << 10;

/// Encrypts [upload], brings it to the servers of WhatsApp, and gives what a
/// message says about it.
///
/// Throws a [WaNotSent] with `WaRefusal.upload`, and before the servers are known
/// whatever a query throws.
Future<MediaMessage> uploadMedia(
  MediaNet net,
  MediaHosts hosts,
  WaUpload upload,
  CancelToken cancel, {
  required DateTime now,
}) async {
  final key = randomBytes(32);
  final sealed = await sealFile(upload, MediaKeys(key, upload.kind));
  cancel.throwIfCancelled();
  final (url, path) = await _bring(net, hosts, upload.kind, sealed, cancel);
  return MediaMessage(
    kind: switch (upload.kind) {
      WaFileKind.image => MediaKind.image,
      WaFileKind.video => MediaKind.video,
      WaFileKind.audio || WaFileKind.voice => MediaKind.audio,
      WaFileKind.document => MediaKind.document,
      WaFileKind.sticker => MediaKind.sticker,
    },
    url: url,
    mimeType: upload.mimeType,
    title: upload.name,
    name: upload.name,
    hash: sealed.hash,
    size: upload.content.length,
    seconds: upload.seconds,
    isVoice: upload.kind == WaFileKind.voice ? true : null,
    height: upload.height,
    width: upload.width,
    key: key,
    encryptedHash: sealed.encryptedHash,
    path: path,
    keyTimestamp: now.millisecondsSinceEpoch ~/ 1000,
    thumbnail: upload.thumbnail,
  );
}

/// An encrypted file, with the MAC at its end.
typedef SealedFile = ({
  Uint8List bytes,
  Uint8List hash,
  Uint8List encryptedHash,
});

/// Encrypts the content of [upload].
Future<SealedFile> sealFile(WaUpload upload, MediaKeys keys) async {
  final WaUpload(:content) = upload;
  final cipher = AesCbcEncrypter(keys.cipher, keys.iv);
  final mac = RunningHash.hmac(keys.mac)..add(keys.iv);
  final hash = RunningHash.sha256();
  final encryptedHash = RunningHash.sha256();
  final bytes = Uint8List(
    (content.length ~/ 16 + 1) * 16 + MediaKeys.macLength,
  );
  var at = 0;
  void write(List<int> part) {
    encryptedHash.add(part);
    bytes.setAll(at, part);
    at += part.length;
  }

  for (var from = 0; from < content.length; from += _atOnce) {
    final part = Uint8List.sublistView(
      content,
      from,
      min(from + _atOnce, content.length),
    );
    hash.add(part);
    final sealed = cipher.add(part);
    mac.add(sealed);
    write(sealed);
    await letOthersRun();
  }
  final last = cipher.finish();
  mac.add(last);
  write(last);
  write(Uint8List.sublistView(mac.finish(), 0, MediaKeys.macLength));
  return (
    bytes: bytes,
    hash: hash.finish(),
    encryptedHash: encryptedHash.finish(),
  );
}

Future<(String?, String)> _bring(
  MediaNet net,
  MediaHosts hosts,
  WaFileKind kind,
  SealedFile sealed,
  CancelToken cancel,
) async {
  final token = base64Url.encode(sealed.encryptedHash).replaceAll('=', '');
  final folder = switch (kind) {
    WaFileKind.image || WaFileKind.sticker => 'image',
    WaFileKind.video => 'video',
    WaFileKind.audio || WaFileKind.voice => 'audio',
    WaFileKind.document => 'document',
  };
  for (var attempt = 0; attempt < 2; attempt++) {
    final places = await hosts.get(cancel);
    final auth = Uri.encodeQueryComponent(places.auth);
    for (final host in places.hosts) {
      final uri = net.place(
        host,
        '/mms/$folder/$token?auth=$auth&token=$token',
      );
      if (uri == null) continue;
      try {
        return await _post(net, uri, sealed.bytes, cancel);
      } on _AuthEnded {
        break;
      } on Exception catch (error) {
        cancel.throwIfCancelled();
        _log.info('A server did not take a file: ${error.runtimeType}');
      }
    }
    // The next attempt has new places, in case it was these.
    hosts.forget();
  }
  throw const WaNotSent(WaRefusal.upload);
}

Future<(String?, String)> _post(
  MediaNet net,
  Uri uri,
  Uint8List bytes,
  CancelToken cancel,
) async {
  final client = net.open();
  final forgetCancel = cancel.onCancel((_) => client.close(force: true));
  try {
    return await _send(client, uri, bytes).timeout(_patienceFor(bytes));
  } finally {
    forgetCancel();
    client.close(force: true);
  }
}

/// A slow network brings some ten kilobytes each second.
Duration _patienceFor(Uint8List bytes) =>
    Duration(seconds: 60 + bytes.length ~/ (16 << 10));

Future<(String?, String)> _send(
  HttpClient client,
  Uri uri,
  Uint8List bytes,
) async {
  final request = await client.postUrl(uri);
  request
    ..followRedirects = false
    ..contentLength = bytes.length
    ..headers.set('Origin', 'https://web.whatsapp.com')
    ..headers.contentType = ContentType('application', 'octet-stream')
    ..add(bytes);
  final response = await request.close();
  if (response.statusCode == HttpStatus.unauthorized ||
      response.statusCode == HttpStatus.forbidden) {
    throw const _AuthEnded();
  }
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('Not taken: ${response.statusCode}');
  }
  final text = BytesBuilder(copy: false);
  await for (final part in response) {
    text.add(part);
    if (text.length > _longestAnswer) throw const HttpException('Too long');
  }
  final answer = asJsonMap(jsonDecode(utf8.decode(text.takeBytes())));
  final path = answer?.str('direct_path');
  if (path == null || !MediaNet.isPath(path)) {
    throw const HttpException('No path');
  }
  return (answer?.str('url'), path);
}

const int _longestAnswer = 64 << 10;

final class _AuthEnded implements Exception {
  const _AuthEnded();
}
