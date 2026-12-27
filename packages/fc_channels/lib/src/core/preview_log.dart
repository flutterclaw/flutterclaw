import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Remembers which previews are visible, so that one that was cut off by the
/// end of the process does not stay in the chat as half an answer.
final class PreviewLog {
  PreviewLog(this._storage) {
    for (final MapEntry(:key, :value) in _storage.readAll(_prefix).entries) {
      try {
        final json = tryDecodeJsonObject(value) ?? const {};
        _leftovers.add((
          target: DeliveryTarget.fromJson(json.requireObject('target')),
          preview: json.requireStr('preview'),
        ));
      } on JsonShapeError {
        _storage.write(key, null);
      }
    }
  }

  static const String _prefix = 'channels.previews.';

  final KeyValueStore _storage;
  final List<({DeliveryTarget target, String preview})> _leftovers = [];

  static String _keyOf(DeliveryTarget target, String preview) =>
      '$_prefix${target.channel}.${target.chatId}.$preview';

  void add(DeliveryTarget target, String preview) => _storage.write(
    _keyOf(target, preview),
    canonicalJson({'target': target.toJson(), 'preview': preview}),
  );

  /// The preview became an answer or is gone.
  void remove(DeliveryTarget target, String preview) =>
      _storage.write(_keyOf(target, preview), null);

  /// The previews of an earlier process on [channel], each of them once.
  List<({DeliveryTarget target, String preview})> takeLeftovers(
    String channel,
  ) {
    final own = [
      for (final entry in _leftovers)
        if (entry.target.channel == channel) entry,
    ];
    _leftovers.removeWhere((entry) => entry.target.channel == channel);
    return own;
  }
}
