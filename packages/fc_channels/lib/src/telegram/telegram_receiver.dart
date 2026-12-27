import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import 'telegram_api.dart';
import 'telegram_updates.dart';

final _log = Logger('fc.channels.telegram');

const _updateTypes = [
  'message',
  'callback_query',
  'stopped_message_generation',
];

/// Telegram picks update ids at random after a week without updates, so an
/// older offset could hide new ones.
const _offsetLifetime = Duration(days: 6);

/// Another program asked for the updates of the bot at the same time.
final class TelegramConflict implements Exception {
  const TelegramConflict();
}

/// Fetches updates and hands them to the core.
///
/// The offset moves past an update only once it is stored, and it is remembered,
/// so that a restart neither loses nor repeats anything.
final class TelegramReceiver {
  TelegramReceiver({
    required this._api,
    required this._updates,
    required this._link,
    required this._clock,
  });

  final TelegramApi _api;
  final TelegramUpdates _updates;
  final ChannelLink _link;
  final Clock _clock;

  /// Answers to button taps, which run beside the updates.
  final Set<Future<void>> _answers = {};

  String get _offsetKey => 'offset.${_updates.bot.id}';

  int? get _offset {
    final [next, ...at] = (_link.recall(_offsetKey) ?? '').split(':');
    final written = int.tryParse(at.join());
    if (written == null) return null;
    final age = _clock.now().difference(dateTimeFromEpochSeconds(written));
    return age > _offsetLifetime ? null : int.tryParse(next);
  }

  /// Asks once, waiting up to [wait] for something to arrive, and returns how
  /// many updates the offset moved past. Throws a [ChannelProblem] or
  /// [TelegramConflict].
  Future<int> fetch(Duration wait, {required CancelToken cancel}) async {
    final reply = await _api.call(
      'getUpdates',
      params: {
        'offset': _offset,
        'timeout': wait.inSeconds,
        'allowed_updates': _updateTypes,
      },
      timeout: wait + const Duration(seconds: 15),
      cancel: cancel,
    );
    if (reply is TelegramError) {
      throw reply.isConflict ? const TelegramConflict() : reply.problem;
    }
    final result = (reply as TelegramOk).result;
    if (result is! List<Object?>) {
      throw const ChannelProblem.passing('Telegram sent no list of updates.');
    }
    final updates = [
      for (final item in result)
        if (asJsonMap(item) case final update?
            when update.integer('update_id') != null)
          update,
    ];
    for (final update in updates) {
      _answer(update.object('callback_query'), cancel);
    }
    final events = _updates.parse(updates);
    // Handed over together, so that the parts of an album are stored together.
    final stored = [for (final event in events) _handOver(event)];
    for (var i = 0; i < updates.length; i++) {
      final failure = await cancel.race(stored[i]);
      if (failure != null) {
        Error.throwWithStackTrace(failure.$1, failure.$2);
      }
      final next = updates[i].integer('update_id')! + 1;
      final now = _clock.now().millisecondsSinceEpoch ~/ 1000;
      _link.remember(_offsetKey, '$next:$now');
    }
    return updates.length;
  }

  /// Completes with what went wrong instead of throwing, so that a failure is
  /// never left unhandled while an earlier event is awaited.
  Future<(Object, StackTrace)?> _handOver(ChannelEvent? event) async {
    if (event == null) return null;
    try {
      await _link.receive(event);
      return null;
    } catch (error, stack) {
      return (error, stack);
    }
  }

  void _answer(JsonMap? callback, CancelToken cancel) {
    final id = callback?.str('id');
    if (id == null) return;
    late final Future<void> answer;
    answer = () async {
      try {
        await _api.call(
          'answerCallbackQuery',
          params: {'callback_query_id': id},
          timeout: const Duration(seconds: 10),
          cancel: cancel,
        );
      } on ServiceUnreachable catch (error) {
        _log.fine('A button tap was not answered: ${error.reason}');
      } on CancelledException {
        // The adapter is closing; the spinner of the button stops by itself.
      }
    }().whenComplete(() => _answers.remove(answer));
    _answers.add(answer);
  }

  /// Completes when no request of this receiver is running any more.
  Future<void> settle() => Future.wait([..._answers]);
}
