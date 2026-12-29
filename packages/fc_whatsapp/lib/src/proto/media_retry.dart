import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'proto_reader.dart';
import 'proto_writer.dart';

/// Asks the phone that sent a file to upload it again, encrypted in a receipt.
@immutable
final class ServerErrorReceipt {
  const ServerErrorReceipt({this.messageId});

  factory ServerErrorReceipt.read(ProtoReader reader) {
    String? messageId;
    while (reader.moveNext()) {
      if (reader.field == 1) messageId = reader.text();
    }
    return ServerErrorReceipt(messageId: messageId);
  }

  final String? messageId;

  Uint8List toBytes() => (ProtoWriter()..text(1, messageId)).toBytes();
}

/// The answer to a [ServerErrorReceipt].
@immutable
final class MediaRetryNotification {
  const MediaRetryNotification({this.messageId, this.path, this.result});

  factory MediaRetryNotification.read(ProtoReader reader) {
    String? messageId;
    String? path;
    int? result;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          messageId = reader.text();
        case 2:
          path = reader.text();
        case 3:
          result = reader.integer();
      }
    }
    return MediaRetryNotification(
      messageId: messageId,
      path: path,
      result: result,
    );
  }

  /// The [result] when the file is there again.
  static const success = 1;

  final String? messageId;

  /// Where the file lies now.
  final String? path;
  final int? result;

  Uint8List toBytes() =>
      (ProtoWriter()
            ..text(1, messageId)
            ..text(2, path)
            ..integer(3, result))
          .toBytes();
}
