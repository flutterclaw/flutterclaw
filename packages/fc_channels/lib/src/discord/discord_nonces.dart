import 'package:fc_core/fc_core.dart';

/// Nonces that make a repeated POST return the message of the first one instead
/// of creating another (`enforce_nonce`).
///
/// A nonce is kept only while its message is not known to have arrived, so two
/// equal answers in a row are both posted.
final class DiscordNonces {
  DiscordNonces(this._clock);

  /// Discord looks at the past few minutes only.
  static const _lifetime = Duration(minutes: 3);
  static const _limit = 64;

  final Clock _clock;

  /// By the content of messages that may have arrived.
  final Map<String, DiscordNonce> _unconfirmed = {};

  /// The nonce for [content]: the one of an earlier attempt that may have
  /// arrived, or a new one. Null when that attempt was too long ago for Discord
  /// to recognize it; nobody can tell then whether sending it is a repetition.
  DiscordNonce? take(String content) {
    final now = _clock.elapsed();
    final earlier = _unconfirmed.remove(content);
    if (earlier == null) return DiscordNonce._('fc${randomHex(11)}', now);
    return now - earlier._since > _lifetime ? null : earlier;
  }

  /// The attempt to send [content] with [nonce] was not confirmed. Without
  /// [mayHaveArrived] it certainly failed, which says nothing about an earlier
  /// attempt with the same nonce.
  void unconfirmed(
    String content,
    DiscordNonce nonce, {
    required bool mayHaveArrived,
  }) {
    if (!mayHaveArrived && !nonce._mayHaveArrived) return;
    nonce._mayHaveArrived = true;
    if (_unconfirmed.length >= _limit) {
      _unconfirmed.remove(_unconfirmed.keys.first);
    }
    _unconfirmed[content] = nonce;
  }
}

final class DiscordNonce {
  DiscordNonce._(this.value, this._since);

  /// At most 25 characters.
  final String value;
  final Duration _since;
  bool _mayHaveArrived = false;
}
