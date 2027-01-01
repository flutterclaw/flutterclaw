import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';
import 'channel_rules.dart';

/// A code that was made, and until when it is good.
final class OwnerCode {
  const OwnerCode._(this._code, this._until, this._owners);

  final String _code;
  final Duration _until;

  /// Who the owners were when it was made.
  final Set<String> _owners;
}

/// The link with which the owner opens the chat of a channel for the first time.
///
/// The app makes it once the owner has confirmed it on the phone, and the
/// messenger sends the code in it as `/start <code>`. Whoever sends it becomes an
/// owner, so it is good for one message and a short time, and there is never more
/// than one. It is only in memory: after a restart there is none, and the owner is
/// asked with a card like everybody who writes without it.
final class OwnerLink {
  OwnerLink(this._clock);

  static const Duration lasts = Duration(minutes: 10);

  /// A messenger allows only these letters, and no more than 64.
  static final RegExp _start = RegExp(r'^/start\s+([A-Za-z0-9_-]{22})\s*$');

  final Clock _clock;
  OwnerCode? _open;

  /// Makes a code, which takes the place of the one before it.
  String make(ChannelRules rules) {
    final code = randomToken(16);
    _open = OwnerCode._(code, _clock.elapsed() + lasts, rules.owners);
    return code;
  }

  /// The code that [event] begins the chat with, or something of the same form.
  static String? codeIn(ChannelEvent event) => event is MessageReceived
      ? _start.firstMatch(event.text.trim())?.group(1)
      : null;

  /// Spends the code, if [code] is the one that is good now. Nobody can use it
  /// afterwards, whatever becomes of the message.
  OwnerCode? take(String code) {
    final open = _open;
    if (open == null) return null;
    if (_clock.elapsed() >= open._until) {
      _open = null;
      return null;
    }
    if (!constantTimeEquals(open._code, code)) return null;
    _open = null;
    return open;
  }

  /// For a message that comes again, because the phone could not write down what
  /// follows from it.
  void putBack(OwnerCode code) => _open ??= code;

  /// The owner has changed the settings. They need no link any more once they have
  /// said who they are, or when nobody is answered.
  void settle(ChannelRules rules) {
    final open = _open;
    if (open == null) return;
    final isSame =
        rules.owners.length == open._owners.length &&
        rules.owners.containsAll(open._owners);
    if (!rules.isEnabled || !isSame) _open = null;
  }

  /// For another account, whose chat the link does not open.
  void clear() => _open = null;
}
