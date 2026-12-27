import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';

/// The addresses through which a slash command can be answered where the bot
/// is not a member. Slack accepts five answers within thirty minutes.
///
/// Only the person who used the command sees such an answer, so it must be the
/// answer to that very command.
final class SlackReplies {
  SlackReplies(this._clock);

  static const _lifetime = Duration(minutes: 29);
  static const _uses = 5;

  final Clock _clock;
  final List<_Waiting> _waiting = [];

  void add(MessageReceived command, Uri url) {
    _prune();
    _waiting.add(_Waiting(command, url, _clock.elapsed() + _lifetime));
  }

  /// The address for an answer in [channel] to the event [replyTo], counting
  /// this use. Direct chats do not name the event; there it is found when one
  /// person alone used commands. The address is a secret.
  Uri? take(String channel, String? replyTo) {
    _prune();
    final here = _waiting.where((it) => it.command.chat.id == channel);
    final _Waiting? waiting;
    if (replyTo != null) {
      waiting = here.where((it) => it.command.id == replyTo).firstOrNull;
    } else {
      final people = {for (final it in here) it.command.sender.id};
      waiting = people.length == 1 ? here.last : null;
    }
    if (waiting == null) return null;
    if (--waiting.left == 0) _waiting.remove(waiting);
    return waiting.url;
  }

  void _prune() => _waiting.removeWhere((it) => it.expires <= _clock.elapsed());
}

final class _Waiting {
  _Waiting(this.command, this.url, this.expires);

  final MessageReceived command;
  final Uri url;
  final Duration expires;
  int left = SlackReplies._uses;
}
