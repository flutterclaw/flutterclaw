import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/held_request.dart';
import '../adapter/service_client.dart';
import 'telegram_api.dart';
import 'telegram_updates.dart';

final _log = Logger('fc.channels.telegram');

const _updateTypes = [
  'message',
  'edited_message',
  'callback_query',
  'message_reaction',
  'stopped_message_generation',
];

/// Telegram picks update ids at random after a week without updates, so an
/// older offset could hide new ones.
const _offsetLifetime = Duration(days: 6);

/// Another program asked for the updates of the bot at the same time.
final class TelegramConflict implements Exception {
  const TelegramConflict();
}

/// Updates that may wait to be stored before more are fetched.
const _mostWaiting = 300;

/// Fetches updates and hands them to the core.
///
/// Telegram forgets an update once a later one is asked for. Asking only after
/// the core is done would keep the rest of a long text, or a /stop, waiting
/// behind a download. So the updates themselves are kept on disk until the core
/// has taken care of them, and the offset moves on at once.
final class TelegramReceiver {
  /// Works until [cancel] fires. Call [resume] first.
  TelegramReceiver({
    required this._api,
    required this._updates,
    required this._link,
    required this._clock,
    required CancelToken cancel,
  }) : _life = cancel.child();

  final TelegramApi _api;
  final TelegramUpdates _updates;
  final ChannelLink _link;
  final Clock _clock;

  late final HeldRequest _asking = HeldRequest(_clock);

  /// Also ends when an update could not be stored.
  final CancelToken _life;
  (Object, StackTrace)? _failure;

  /// Updates the core has not taken care of, by their id.
  final Map<int, JsonMap> _waiting = {};
  final Set<Future<void>> _handing = {};

  /// Answers to button taps, which run beside the updates.
  final Set<Future<void>> _answers = {};

  String get _offsetKey => 'offset.${_updates.bot.id}';
  String get _waitingKey => 'updates.${_updates.bot.id}';

  int? get _offset {
    final [next, ...at] = (_link.recall(_offsetKey) ?? '').split(':');
    final written = int.tryParse(at.join());
    if (written == null) return null;
    final age = _clock.now().difference(dateTimeFromEpochSeconds(written));
    return age > _offsetLifetime ? null : int.tryParse(next);
  }

  /// Hands over what an earlier connection fetched and could not finish.
  void resume() {
    final kept = tryDecodeJsonObject(_link.recall(_waitingKey));
    _keep(kept?.objects('updates') ?? const [])();
  }

  /// Asks once, waiting up to [wait] for something to arrive, and returns how
  /// many updates came. They are on disk then. Throws a [ChannelProblem], a
  /// [TelegramConflict], or what kept an earlier update from being stored.
  Future<int> fetch(Duration wait) => _orFailure(() async {
    while (_waiting.length >= _mostWaiting) {
      await _life.race(Future.any(_handing));
    }
    final limit = wait + const Duration(seconds: 15);
    final reply = await _asking.run(
      limit,
      (cancel) => _api.call(
        'getUpdates',
        params: {
          'offset': _offset,
          'timeout': wait.inSeconds,
          'allowed_updates': _updateTypes,
        },
        timeout: limit,
        cancel: cancel,
      ),
      cancel: _life,
    );
    // Asking without waiting shows at once whether Telegram can be reached.
    if (reply == null) return fetch(Duration.zero);
    _checked();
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
    if (updates.isEmpty) return 0;
    for (final update in updates) {
      _answer(update.object('callback_query'));
    }
    final handOver = _keep(updates);
    final next = updates.last.integer('update_id')! + 1;
    final now = _clock.now().millisecondsSinceEpoch ~/ 1000;
    _link.remember(_offsetKey, '$next:$now');
    handOver();
    return updates.length;
  });

  /// Gives up a request whose answer is overdue and asks anew. Completes when
  /// Telegram has answered that.
  Future<void> check() async {
    if (_asking.check()) _checking ??= Completer();
    await _checking?.future;
  }

  Completer<void>? _checking;

  void _checked() {
    _checking?.complete();
    _checking = null;
  }

  /// Completes when the core has taken care of everything that was fetched.
  Future<void> get stored => _orFailure(() async {
    while (_handing.isNotEmpty) {
      await _life.race(Future.wait([..._handing]));
    }
  });

  Future<T> _orFailure<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on CancelledException {
      if (_failure case (final error, final stack)?) {
        Error.throwWithStackTrace(error, stack);
      }
      rethrow;
    }
  }

  /// Writes down the updates that hold something and returns what hands them
  /// over. That happens for all together, so that the parts of an album are
  /// stored together.
  void Function() _keep(List<JsonMap> updates) {
    final events = <int, ChannelEvent>{};
    for (final (index, event) in _updates.parse(updates).indexed) {
      final update = updates[index];
      final id = update.integer('update_id');
      if (event == null || id == null || _waiting.containsKey(id)) continue;
      events[id] = event;
      _waiting[id] = update;
    }
    if (events.isEmpty) return () {};
    _save();
    return () {
      late final Future<void> handing;
      handing = _give(events).whenComplete(() => _handing.remove(handing));
      _handing.add(handing);
    };
  }

  Future<void> _give(Map<int, ChannelEvent> events) async {
    void fail(Object error, StackTrace stack) {
      _failure ??= (error, stack);
      _life.cancel('not stored');
    }

    await Future.wait([
      for (final MapEntry(key: id, value: event) in events.entries)
        _link.receive(event).then((_) {
          _waiting.remove(id);
        }, onError: fail),
    ]);
    try {
      _save();
    } on Object catch (error, stack) {
      fail(error, stack);
    }
  }

  void _save() => _link.remember(
    _waitingKey,
    _waiting.isEmpty
        ? null
        : canonicalJson({
            'updates': [..._waiting.values],
          }),
  );

  void _answer(JsonMap? callback) {
    final id = callback?.str('id');
    if (id == null) return;
    late final Future<void> answer;
    answer = () async {
      try {
        await _api.call(
          'answerCallbackQuery',
          params: {'callback_query_id': id},
          timeout: const Duration(seconds: 10),
          cancel: _life,
        );
      } on ServiceUnreachable catch (error) {
        _log.fine('A button tap was not answered: ${error.reason}');
      } on CancelledException {
        // The adapter is closing; the spinner of the button stops by itself.
      }
    }().whenComplete(() => _answers.remove(answer));
    _answers.add(answer);
  }

  /// Ends every request of this receiver and completes when none is left.
  Future<void> close() async {
    _life.cancel('closed');
    _checked();
    await Future.wait([..._answers]);
    _life.dispose();
  }
}
