import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:path/path.dart' as p;

import 'packs.dart';

/// What came is not what was asked for.
final class DamagedDownload implements Exception {
  const DamagedDownload();

  @override
  String toString() => 'DamagedDownload';
}

/// The files of TinyASR on this phone. One that has its name is complete and was
/// checked.
final class ModelStore {
  ModelStore(
    this.directory, {
    this.voice = tinyAsrVoice,
    HttpClient Function()? connect,
  }) : _connect = connect ?? HttpClient.new;

  final Directory directory;

  /// Belongs to every model.
  final TinyAsrFile voice;
  final HttpClient Function() _connect;

  /// Without a byte for so long, the connection is dead.
  static const Duration _patience = Duration(seconds: 30);

  File fileOf(TinyAsrFile file) => File(p.join(directory.path, file.name));

  bool has(TinyAsrPack pack) =>
      fileOf(pack.model).existsSync() && fileOf(voice).existsSync();

  /// Downloads what is missing of [pack], and then deletes the models for other
  /// languages. [onProgress] hears how much is done, from 0 to 1.
  Future<void> fetch(
    TinyAsrPack pack, {
    required CancelToken cancel,
    required void Function(double done) onProgress,
  }) async {
    await directory.create(recursive: true);
    final missing = [
      for (final file in [voice, pack.model])
        if (!fileOf(file).existsSync()) file,
    ];
    final all = missing.fold(0, (sum, file) => sum + file.bytes);
    final client = _connect()
      ..connectionTimeout = _patience
      // What is checked is the compressed file.
      ..autoUncompress = false;
    final stop = cancel.onCancel((_) => client.close(force: true));
    try {
      var done = 0;
      for (final file in missing) {
        await _fetch(client, file, cancel, (bytes) {
          done += bytes;
          onProgress(done / all);
        });
      }
    } on Object {
      // Closing the connection looks like a failure of the network.
      cancel.throwIfCancelled();
      rethrow;
    } finally {
      stop();
      client.close(force: true);
    }
    cancel.throwIfCancelled();
    await _deleteBut({voice.name, pack.model.name});
  }

  Future<void> _fetch(
    HttpClient client,
    TinyAsrFile file,
    CancelToken cancel,
    void Function(int bytes) onBytes,
  ) async {
    final request = await client.getUrl(file.uri);
    final response = await request.close().timeout(_patience);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Status ${response.statusCode}');
    }
    final part = File('${fileOf(file).path}.part');
    final digest = _Digest();
    final hash = sha256.startChunkedConversion(digest);
    var length = 0;
    try {
      final unpacked = response
          .timeout(_patience)
          .map((bytes) {
            cancel.throwIfCancelled();
            length += bytes.length;
            // Or a wrong answer could fill the phone.
            if (length > file.bytes) throw const DamagedDownload();
            hash.add(bytes);
            onBytes(bytes.length);
            return bytes;
          })
          .transform(gzip.decoder);
      await unpacked.pipe(part.openWrite());
      hash.close();
      if (digest.value.toString() != file.sha256) throw const DamagedDownload();
      cancel.throwIfCancelled();
      await part.rename(fileOf(file).path);
    } on FormatException {
      throw const DamagedDownload();
    } finally {
      if (part.existsSync()) await part.delete();
    }
  }

  Future<void> clear() => _deleteBut(const {});

  Future<void> _deleteBut(Set<String> names) async {
    if (!directory.existsSync()) return;
    await for (final entry in directory.list()) {
      if (entry is File && !names.contains(p.basename(entry.path))) {
        await entry.delete();
      }
    }
  }
}

final class _Digest implements Sink<Digest> {
  late final Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
