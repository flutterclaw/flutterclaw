import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart' show BlobRef;
import 'package:fc_runtime/fc_runtime.dart';

/// The files of the agents, for the tools of the phone, which run in the isolate
/// of the app.
final class NodeMedia implements MediaService {
  const NodeMedia(this._node);

  final NodeIsolate _node;

  @override
  Future<Attachment> import(
    Stream<List<int>> bytes, {
    required String name,
    required String mimeType,
  }) async {
    final all = BytesBuilder(copy: false);
    await bytes.forEach(all.add);
    // Handed over instead of copied: a picture is several megabytes.
    final handed = TransferableTypedData.fromList([all.takeBytes()]);
    return _node.run(_import(handed, name, mimeType));
  }

  static Future<Attachment> Function(LocalNode node) _import(
    TransferableTypedData bytes,
    String name,
    String mimeType,
  ) =>
      (node) => node.runtime.media.import(
        Stream.value(bytes.materialize().asUint8List()),
        name: name,
        mimeType: mimeType,
      );

  @override
  Stream<List<int>> open(BlobRef blob) => _node.watch(_open(blob));

  static Stream<List<int>> Function(LocalNode node) _open(BlobRef blob) =>
      (node) => node.runtime.media.open(blob);

  /// Would have to wait for the other isolate, which this cannot.
  @override
  Attachment? attachment(String id) =>
      throw UnsupportedError('Ask next to the agent');
}
