import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:logging/logging.dart';

import '../api/messages.dart';
import '../crypto/primitives.dart';
import 'media_hosts.dart';
import 'media_keys.dart';
import 'media_net.dart';
import 'running_hash.dart';

final Logger _log = Logger('fc.whatsapp.media');

/// How much of a file is taken whose sender did not say how large it is.
const int _mostUnsaid = 100 << 20;

/// How long a server may send nothing.
const Duration _silence = Duration(seconds: 60);

/// The content of [file], decrypted piece by piece.
///
/// What it is becomes sure only at the end: a stream that throws a [WaFileGone]
/// gave something that nobody may use. Throws an [IOException] or a
/// [TimeoutException] when no server can be reached. [hosts] are asked for other
/// servers than the usual one.
Stream<Uint8List> downloadMedia(
  MediaNet net,
  WaFile file,
  CancelToken cancel, {
  MediaHosts? hosts,
}) async* {
  cancel.throwIfCancelled();
  final client = net.open();
  final forgetCancel = cancel.onCancel((_) => client.close(force: true));
  try {
    final response = await _fetch(net, client, file, hosts, cancel);
    // Not `yield*`, which would send errors past this.
    await for (final part in openFile(file, response.timeout(_silence))) {
      yield part;
    }
  } on Exception {
    // Closing the client looks like a lost connection.
    cancel.throwIfCancelled();
    rethrow;
  } finally {
    forgetCancel();
    client.close(force: true);
  }
}

/// The first answer that has the file.
Future<HttpClientResponse> _fetch(
  MediaNet net,
  HttpClient client,
  WaFile file,
  MediaHosts? hosts,
  CancelToken cancel,
) async {
  if (!MediaNet.isPath(file.path)) throw const WaFileGone(isDamaged: true);
  Object? problem;
  final tried = <String>{};
  Future<HttpClientResponse?> from(String host) async {
    if (!tried.add(host)) return null;
    final uri = net.place(host, file.path);
    if (uri == null) return null;
    try {
      return await _get(net, client, uri).timeout(_silence);
    } on Exception catch (error) {
      cancel.throwIfCancelled();
      if (error is WaFileGone) rethrow;
      // Whether one of them may still give it is what counts in the end.
      if (problem == null || error is! _Refused) problem = error;
      return null;
    }
  }

  if (await from(MediaNet.usual) case final response?) return response;
  if (hosts != null) {
    final places = await hosts.get(cancel);
    for (final host in places.hosts) {
      if (await from(host) case final response?) return response;
    }
  }
  throw switch (problem) {
    _Refused() => const WaFileGone(),
    final Exception error => error,
    _ => const WaFileGone(isDamaged: true),
  };
}

/// Throws a [WaFileGone] when the file is not there any more, and an
/// [HttpException] for anything else that is no file.
Future<HttpClientResponse> _get(
  MediaNet net,
  HttpClient client,
  Uri uri, [
  int redirects = 0,
]) async {
  final request = await client.getUrl(uri);
  // By hand, because the client would follow anywhere.
  request
    ..followRedirects = false
    ..headers.set('Origin', 'https://web.whatsapp.com');
  final response = await request.close();
  if (response.isRedirect && redirects < 3) {
    final next = uri.resolve(
      response.headers.value(HttpHeaders.locationHeader) ?? '',
    );
    if (!net.mayAsk(next)) throw const HttpException('Leads elsewhere');
    return _get(net, client, next, redirects + 1);
  }
  switch (response.statusCode) {
    case HttpStatus.ok:
      return response;
    case HttpStatus.notFound || HttpStatus.gone:
      throw const WaFileGone();
    case final code:
      _log.info('A file was not given: $code');
      if (code >= 400 && code < 500) throw const _Refused();
      throw HttpException('No file: $code');
  }
}

/// A server will not give the file, also later. Another one may.
final class _Refused implements Exception {
  const _Refused();
}

/// The content of [file] from its encrypted [bytes]. See [downloadMedia] for when
/// it can be used.
Stream<Uint8List> openFile(WaFile file, Stream<List<int>> bytes) async* {
  final keys = MediaKeys(file.key, file.kind);
  final cipher = AesCbcDecrypter(keys.cipher, keys.iv);
  final mac = RunningHash.hmac(keys.mac)..add(keys.iv);
  final whole = RunningHash.sha256();
  final content = RunningHash.sha256();
  final most = _longest(file.bytes);
  // The last bytes are the MAC, and nobody knows before the end which are the
  // last.
  var held = Uint8List(0);
  var length = 0;
  try {
    await for (final part in bytes) {
      length += part.length;
      if (length > most) throw const WaFileGone(isDamaged: true);
      whole.add(part);
      final both = Uint8List(held.length + part.length)
        ..setAll(0, held)
        ..setAll(held.length, part);
      final end = max(0, both.length - MediaKeys.macLength);
      held = Uint8List.sublistView(both, end);
      final ready = Uint8List.sublistView(both, 0, end);
      mac.add(ready);
      final plain = cipher.add(ready);
      content.add(plain);
      if (plain.isNotEmpty) yield plain;
    }
    final isWhole =
        constantTimeEquals(whole.finish(), file.encryptedHash) &&
        constantTimeEquals(
          Uint8List.sublistView(mac.finish(), 0, MediaKeys.macLength),
          held,
        );
    if (!isWhole) throw const WaFileGone(isDamaged: true);
    final last = cipher.finish();
    content.add(last);
    if (!constantTimeEquals(content.finish(), file.hash)) {
      throw const WaFileGone(isDamaged: true);
    }
    if (last.isNotEmpty) yield last;
  } on CryptoFailure {
    throw const WaFileGone(isDamaged: true);
  }
}

/// How long the encrypted file can be: padding up to a block, and the MAC.
int _longest(int? size) =>
    size == null ? _mostUnsaid : (size ~/ 16 + 1) * 16 + MediaKeys.macLength;
