import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import 'keyed_mutex.dart';
import 'supervisor.dart';

/// Everything the core sends goes through here, one request per chat at a time:
/// messages keep their order, and services limit how fast one chat may be
/// written to.
final class Outlets {
  Outlets(this._supervisorOf);

  final Supervisor? Function(String channel) _supervisorOf;
  final KeyedMutex<(String, String)> _chats = KeyedMutex();

  ChannelTraits traitsOf(String channel) =>
      _supervisorOf(channel)?.kind.traits ?? const ChannelTraits();

  bool canSend(String channel) => _supervisorOf(channel)?.canSend ?? false;

  bool isBusy(DeliveryTarget target) =>
      _chats.isBusy((target.channel, target.chatId));

  /// How long the answer waits for the mark. In a connection that has died without
  /// a word it takes most of a minute until that is known.
  static const Duration _markPatience = Duration(seconds: 3);

  /// Marks a message as seen, where the messenger can. Nothing depends on it.
  Future<void> markSeen(DeliveryTarget target, String messageId) async {
    try {
      await run(target, (adapter, cancel) async {
        if (adapter case final ChannelReactions reactions) {
          await reactions
              .markSeen(target, messageId, cancel: cancel)
              .timeout(_markPatience, onTimeout: () {});
        }
      });
    } on ChannelProblem {
      // The channel is gone, and the mark with it.
    } on CancelledException {
      // The channel was turned off meanwhile.
    }
  }

  /// Asks [channel] about something that has arrived. It does not wait for what
  /// is being sent, and works before the connection stands.
  Future<T> read<T>(
    String channel,
    Future<T> Function(ChannelAdapter adapter, CancelToken cancel) body, {
    required CancelToken cancel,
  }) async {
    final supervisor = _supervisorOf(channel);
    if (supervisor == null) {
      throw const ChannelProblem.passing('There is no such channel');
    }
    return supervisor.request(body, cancel: cancel, isAboutMessage: true);
  }

  /// Runs [body] when it is the turn of this request. Throws a [ChannelProblem]
  /// when the channel is not connected then, and a [CancelledException] when
  /// [cancel] fired meanwhile. Nothing was sent in both cases.
  Future<T> run<T>(
    DeliveryTarget target,
    Future<T> Function(ChannelAdapter adapter, CancelToken cancel) body, {
    CancelToken? cancel,
  }) => _chats.run((target.channel, target.chatId), () {
    cancel?.throwIfCancelled();
    final supervisor = _supervisorOf(target.channel);
    if (supervisor == null) {
      throw const ChannelProblem.passing('There is no such channel');
    }
    return supervisor.request(body, cancel: cancel);
  });
}
