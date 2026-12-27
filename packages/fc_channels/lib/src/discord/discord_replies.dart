import 'package:fc_core/fc_core.dart';

/// The tokens with which the bot may answer its application commands.
///
/// A token lives 15 minutes. The first thing sent to the channel of a command
/// takes the place of the "thinking" sign, and later edits of that message go
/// through the token as well.
final class DiscordReplies {
  DiscordReplies(this._clock);

  static const _lifetime = Duration(minutes: 14, seconds: 30);

  final Clock _clock;
  final List<PendingReply> _waiting = [];

  /// Message id to the reply that created the message.
  final Map<String, PendingReply> _messages = {};

  /// Remembers a command that was deferred.
  void deferred({
    required String interactionId,
    required String applicationId,
    required String token,
    required String channelId,
  }) {
    _prune();
    _waiting.add(
      PendingReply._(
        interactionId: interactionId,
        applicationId: applicationId,
        token: token,
        channelId: channelId,
        expires: _clock.elapsed() + _lifetime,
      ),
    );
  }

  /// Takes the command that a message to [channelId] answers: the one named by
  /// [replyTo] (`interaction:<id>`), or without [replyTo] the oldest one.
  PendingReply? claim(String channelId, String? replyTo) {
    _prune();
    final at = _waiting.indexWhere(
      (it) =>
          it.channelId == channelId &&
          (replyTo == null || replyTo == 'interaction:${it.interactionId}'),
    );
    return at < 0 ? null : _waiting.removeAt(at);
  }

  /// Puts back a claim that was not used.
  void release(PendingReply reply) => _waiting.insert(0, reply);

  void created(String messageId, PendingReply reply) =>
      _messages[messageId] = reply;

  /// The token that may edit [messageId], while it is valid.
  PendingReply? forMessage(String messageId) {
    _prune();
    return _messages[messageId];
  }

  void forget(String messageId) => _messages.remove(messageId);

  void _prune() {
    final now = _clock.elapsed();
    _waiting.removeWhere((it) => it.expires <= now);
    _messages.removeWhere((_, it) => it.expires <= now);
  }
}

final class PendingReply {
  const PendingReply._({
    required this.interactionId,
    required this.applicationId,
    required this.token,
    required this.channelId,
    required this.expires,
  });

  final String interactionId;
  final String applicationId;

  /// A secret: it posts as the bot.
  final String token;
  final String channelId;
  final Duration expires;
}
