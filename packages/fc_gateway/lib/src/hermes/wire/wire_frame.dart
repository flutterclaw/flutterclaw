import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

/// A message to one or more clients, encoded once for all of them.
final class WireFrame {
  WireFrame(this.text);

  WireFrame.json(JsonMap message) : this(jsonEncode(message));

  /// An event notification. [params] is its JSON text without the number.
  WireFrame.event(String params, {int? sequence})
    : this(
        sequence == null
            ? '{"jsonrpc":"2.0","method":"event","params":$params}'
            : '{"jsonrpc":"2.0","method":"event","params":'
                  '${params.substring(0, params.length - 1)},"seq":$sequence}}',
      );

  final String text;

  /// [text] in UTF-8.
  late final Uint8List bytes = utf8.encode(text);
}
