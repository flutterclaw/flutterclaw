import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutterclaw/device/speech/tinyasr/model_store.dart';
import 'package:flutterclaw/device/speech/tinyasr/packs.dart';
import 'package:path/path.dart' as p;

/// Whoever has the models, on this computer. It answers for every address.
final class ModelServer {
  ModelServer._(this._server) {
    _server.listen((request) async {
      final name = request.uri.pathSegments.last;
      asked.add(name);
      await holding;
      final answer = request.response;
      final bytes = _files[name];
      if (bytes == null) {
        answer.statusCode = HttpStatus.notFound;
      } else {
        answer.add(bytes);
      }
      await answer.close();
    });
  }

  static Future<ModelServer> start() async =>
      ModelServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final Map<String, List<int>> _files = {};
  final List<String> asked = [];

  /// Nothing is answered before it completes.
  Future<void>? holding;

  /// Offers a file that holds [text].
  TinyAsrFile offer(String name, String text) {
    final bytes = _files['$name.gz'] = gzip.encode(utf8.encode(text));
    return TinyAsrFile(name, bytes.length, '${sha256.convert(bytes)}');
  }

  /// Other bytes than those that were promised, but as many.
  void damage(TinyAsrFile file) {
    final bytes = [..._files['${file.name}.gz']!];
    bytes[bytes.length ~/ 2] ^= 1;
    _files['${file.name}.gz'] = bytes;
  }

  void lengthen(TinyAsrFile file) =>
      _files['${file.name}.gz'] = [..._files['${file.name}.gz']!, 1];

  void lose(TinyAsrFile file) => _files.remove('${file.name}.gz');

  HttpClient connect() => HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (_, _, _) =>
        Socket.startConnect(InternetAddress.loopbackIPv4, _server.port);

  Future<void> close() => _server.close(force: true);
}

/// The names of the files that a store has.
Set<String> filesOf(ModelStore store) => {
  if (store.directory.existsSync())
    for (final file in store.directory.listSync()) p.basename(file.path),
};
