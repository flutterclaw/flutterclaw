import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'open_model_file.dart';

/// What came is not what was asked for.
final class DamagedModel implements Exception {
  const DamagedModel();

  @override
  String toString() => 'DamagedModel';
}

/// Somebody has called the download off.
final class DownloadPaused implements Exception {
  const DownloadPaused();
}

/// The files of open models on this phone, a directory for each. One that has its
/// name is complete and was checked; a part of one has another ending.
final class OpenModelStore {
  OpenModelStore(this.directory);

  final Directory directory;

  Directory _homeOf(OpenModelFile model) =>
      Directory(p.join(directory.path, model.id));

  File fileOf(OpenModelFile model) =>
      File(p.join(_homeOf(model).path, model.file));

  /// What the engine prepares goes with the model when that is deleted.
  Directory preparedOf(OpenModelFile model) =>
      Directory(p.join(_homeOf(model).path, 'prepared'));

  File _partOf(OpenModelFile model) => File('${fileOf(model).path}.part');

  bool has(OpenModelFile model) => fileOf(model).existsSync();

  /// How many bytes are here of a model that is not complete.
  int doneOf(OpenModelFile model) {
    final part = _partOf(model);
    return part.existsSync() ? part.lengthSync() : 0;
  }

  /// Downloads what is missing of [model], in an isolate of its own: gigabytes
  /// have to be written and checked while the user goes on with something else.
  /// Tells how many bytes are here, and null once it checks them. [paused] ends
  /// it with [DownloadPaused].
  Future<void> fetch(
    OpenModelFile model, {
    required Future<void> paused,
    required void Function(int? done) onProgress,
  }) async {
    final port = ReceivePort();
    var isPaused = false;
    final result = Completer<void>();
    final listening = port.listen((message) {
      switch (message) {
        case (final Object error,):
          if (!result.isCompleted) result.completeError(error);
        // The isolate has come to its end, or was ended.
        case true:
          if (!result.isCompleted) {
            result.completeError(
              isPaused
                  ? const DownloadPaused()
                  : const HttpException('The download stopped'),
            );
          }
        case false:
          if (!result.isCompleted) result.complete();
        case final int? done:
          onProgress(done);
      }
    });
    try {
      final worker = await Isolate.spawn(
        _work,
        (model, fileOf(model).path, port.sendPort),
        paused: true,
        debugName: 'open model',
      );
      worker
        ..addOnExitListener(port.sendPort, response: true)
        ..resume(worker.pauseCapability!);
      unawaited(
        paused.then((_) {
          isPaused = true;
          worker.kill(priority: Isolate.immediate);
        }),
      );
      await result.future;
    } finally {
      await listening.cancel();
      port.close();
    }
  }

  static Future<void> _work((OpenModelFile, String, SendPort) order) async {
    final (model, path, port) = order;
    try {
      await OpenModelDownload(model, File(path)).run(port.send);
      port.send(false);
    } on DamagedModel catch (error) {
      port.send((error,));
    } on FileSystemException catch (error) {
      port.send((FileSystemException(error.message),));
    } on Exception catch (error) {
      port.send((HttpException('${error.runtimeType}'),));
    }
  }

  Future<void> delete(OpenModelFile model) async {
    final home = _homeOf(model);
    if (home.existsSync()) await home.delete(recursive: true);
  }
}

/// One download, in the isolate that runs it.
final class OpenModelDownload {
  const OpenModelDownload(this.model, this.file);

  final OpenModelFile model;
  final File file;

  /// Without a byte for so long, the connection is dead.
  static const Duration _patience = Duration(seconds: 30);

  /// Nobody sees the difference of less.
  static const int _step = 1 << 20;

  Future<void> run(void Function(int? done) onProgress) async {
    final part = File('${file.path}.part');
    await file.parent.create(recursive: true);
    // Another version of the model, from before an update of the app.
    await for (final old in file.parent.list()) {
      if (p.basename(old.path) != p.basename(part.path)) {
        await old.delete(recursive: true);
      }
    }
    if (part.existsSync() && part.lengthSync() > model.bytes) {
      await part.delete();
    }
    if (!part.existsSync() || part.lengthSync() < model.bytes) {
      await _load(part, onProgress);
    }
    onProgress(null);
    final digest = await sha256.bind(part.openRead()).first;
    if (digest.toString() != model.sha256) {
      await part.delete();
      throw const DamagedModel();
    }
    await part.rename(file.path);
  }

  Future<void> _load(File part, void Function(int? done) onProgress) async {
    final client = HttpClient()
      ..connectionTimeout = _patience
      ..autoUncompress = false;
    try {
      final request = await client.getUrl(model.uri);
      var done = part.existsSync() ? part.lengthSync() : 0;
      if (done > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$done-');
      }
      final response = await request.close().timeout(_patience);
      switch (response.statusCode) {
        case HttpStatus.partialContent:
          break;
        case HttpStatus.ok:
          // Whoever sent it does not send parts.
          done = 0;
        default:
          throw HttpException('Status ${response.statusCode}');
      }
      final out = await part.open(
        mode: done > 0 ? FileMode.append : FileMode.write,
      );
      try {
        var told = done;
        onProgress(done);
        await for (final bytes in response.timeout(_patience)) {
          done += bytes.length;
          // Or a wrong answer could fill the phone.
          if (done > model.bytes) throw const DamagedModel();
          await out.writeFrom(bytes);
          if (done - told < _step) continue;
          told = done;
          onProgress(done);
        }
      } finally {
        await out.close();
      }
      if (done < model.bytes) throw const HttpException('It ended too soon');
    } on DamagedModel {
      await part.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}
