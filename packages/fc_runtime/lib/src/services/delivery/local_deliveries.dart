import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/channel.dart';
import '../../api/event.dart';
import '../../api/host.dart';
import '../../api/message_change.dart';
import '../../api/prompt.dart';
import '../../kernel/kernel.dart';
import '../../kernel/ports.dart';
import '../../kernel/refuse.dart';
import 'answer_fate.dart';
import 'delivery_notices.dart';
import 'owners_chat.dart' as owners;

final Logger _log = Logger('fc.deliveries');

/// Sends messages to channels, once each.
///
/// Messages of one chat go out one after the other, so a message that waits for
/// its next attempt holds back the later ones. What may have arrived is never
/// sent again without the user. A message for a channel that is offline costs
/// nothing: the channel says when it is back.
final class LocalDeliveries implements DeliveryLedger {
  LocalDeliveries(
    this._kernel, {
    this.sendTimeout = const Duration(minutes: 5),
  });

  /// How long a channel may take for one message, uploads included, before it
  /// is given up on.
  final Duration sendTimeout;

  static const int maxAttempts = 3;
  static const List<Duration> _retryDelays = [
    Duration(seconds: 30),
    Duration(seconds: 120),
  ];
  static const Duration _staleAfter = Duration(hours: 24);
  static const Duration _afterAFault = Duration(minutes: 1);
  static const Duration _longestRateLimit = Duration(minutes: 15);
  static const int _maxParallel = 4;

  /// Places one channel may take, so that a slow one does not stop the others.
  static const int _maxPerChannel = 2;

  final Kernel _kernel;
  late final AnswerFate _fate = AnswerFate(_kernel);
  late final DeliveryNotices _notices = DeliveryNotices(_kernel);

  /// Messages on their way, by chat.
  final Map<
    (String, String),
    ({String id, CancelToken cancel, Future<void> end})
  >
  _active = {};

  /// Those who wait for an outcome, by delivery.
  final Map<String, Completer<Delivery?>> _awaited = {};
  StreamSubscription<void>? _wakes;
  StreamSubscription<void>? _hubChanges;
  ChannelHub? _hub;
  Timer? _timer;
  Future<WorkLease?>? _lease;
  bool _isStarted = false;

  /// Set when [stop] gave up waiting. Outcomes that come later are not stored:
  /// the database may be closed.
  bool _isAbandoned = false;
  bool _isPumpPlanned = false;

  void start() {
    if (_isStarted) return;
    _isStarted = true;
    _isAbandoned = false;
    if (_kernel.store.isCopy) _kernel.store.deliveries.markAllSending();
    _reportInterrupted();
    _wakes = _kernel.host.wakes.wakes.listen((_) => flush());
    flush();
  }

  /// What was on its way when the last process ended may have arrived. The
  /// user decides about it, so they have to hear of it.
  void _reportInterrupted() {
    final lost = [
      for (final delivery in _kernel.store.deliveries.open)
        if (delivery.status == DeliveryStatus.sending) delivery,
    ];
    if (lost.isEmpty) return;
    _log.warning(
      '${lost.length} messages were on their way when the app was closed.',
    );
    _kernel.store.deliveries.markInterrupted(now: _kernel.now);
    for (final delivery in lost) {
      _tell(
        delivery,
        DeliveryStatus.unknown,
        _kernel.say('The app was closed in the meantime.'),
      );
    }
  }

  /// Interrupts what is on its way and waits up to two seconds for the channels
  /// to say what became of it. Whatever stays open is `unknown` at the next
  /// [start].
  Future<void> stop() async {
    _isStarted = false;
    _timer?.cancel();
    _timer = null;
    _hub = null;
    await _wakes?.cancel();
    await _hubChanges?.cancel();
    final ends = [for (final sending in _active.values) sending.end];
    for (final sending in _active.values) {
      sending.cancel.cancel('shutdown');
    }
    await Future.wait(ends)
        .timeout(const Duration(seconds: 2), onTimeout: () => const []);
    _isAbandoned = true;
    await _releaseLease();
  }

  @override
  Future<Delivery> enqueue(
    OutgoingMessage message, {
    String? sessionId,
    String? admissionId,
  }) async {
    final delivery = enqueueNow(
      message,
      sessionId: sessionId,
      admissionId: admissionId,
    );
    flush();
    return delivery;
  }

  @override
  Delivery enqueueNow(
    OutgoingMessage message, {
    String? sessionId,
    String? admissionId,
  }) {
    final isEmpty = message.text.trim().isEmpty && message.media.isEmpty;
    final needsText = switch (message.change?.act) {
      null || MessageAct.edit => true,
      MessageAct.react || MessageAct.delete => false,
    };
    if (isEmpty && needsText) {
      throw invalid('text', 'There is nothing to send.');
    }
    return _kernel.store.deliveries.enqueue(
      message,
      id: newUuidHex(),
      now: _kernel.now,
      sessionId: sessionId,
      admissionId: admissionId,
    );
  }

  @override
  DeliveryTarget? ownersChat(String channel, {Set<String>? among}) {
    final chat = owners.ownersChat(_kernel, channel, among: among);
    return chat == null ? null : owners.chatOf(chat);
  }

  @override
  List<Delivery> get open => _kernel.store.deliveries.open;

  @override
  Future<Delivery?> outcomeOf(String id, {required Duration within}) async {
    final delivery = _kernel.store.deliveries.find(id);
    if (delivery == null || !_isUnderway(delivery)) return delivery;
    final settled = _awaited[id] ??= Completer();
    try {
      return await settled.future.timeout(within);
    } on TimeoutException {
      return _kernel.store.deliveries.find(id);
    } finally {
      if (identical(_awaited[id], settled)) _awaited.remove(id);
    }
  }

  bool _isUnderway(Delivery delivery) => switch (delivery.status) {
    DeliveryStatus.sending => true,
    DeliveryStatus.pending =>
      _isStarted &&
          (_kernel.channels?.canSend(delivery.message.target.channel) ?? false),
    _ => false,
  };

  @override
  bool hasSent(
    String externalId, {
    required String channel,
    required Set<String> chatIds,
  }) => _kernel.store.deliveries.sentAs(externalId, channel, chatIds) != null;

  @override
  Future<void> retry(String id) async {
    final delivery = _kernel.store.deliveries.find(id);
    switch (delivery?.status) {
      case null:
        throw notFound('id', 'No such message.');
      case DeliveryStatus.failed || DeliveryStatus.unknown:
        _kernel.store.deliveries.restart(id, now: _kernel.now);
        _notices.dismiss(delivery!);
        _fate.waits(delivery);
        _changed(delivery);
        flush();
      case DeliveryStatus.pending ||
          DeliveryStatus.sending ||
          DeliveryStatus.sent:
        break;
    }
  }

  @override
  Future<void> discard(String id) async {
    final delivery = _kernel.store.deliveries.find(id);
    if (delivery == null) return;
    _kernel.store.deliveries.delete(id);
    _awaited.remove(id)?.complete(null);
    for (final sending in _active.values) {
      if (sending.id == id) sending.cancel.cancel('discarded');
    }
    _notices.dismiss(delivery);
    _changed(delivery);
    flush();
  }

  /// Also notices a channel hub that was attached meanwhile.
  @override
  void flush() {
    if (_isPumpPlanned || !_isStarted) return;
    _isPumpPlanned = true;
    scheduleMicrotask(() {
      _isPumpPlanned = false;
      if (!_isStarted) return;
      try {
        _pump();
      } on Exception catch (error, stack) {
        // A full disk, most likely. What waits stays in the store.
        _log.severe('Messages could not be sent', error.runtimeType, stack);
        _timer = Timer(_afterAFault, flush);
      }
    });
  }

  void _pump() {
    final hub = _followHub();
    _timer?.cancel();
    _timer = null;
    if (hub == null) return;
    final now = _kernel.now;
    final seen = <(String, String)>{};
    DateTime? next;
    for (final delivery in _kernel.store.deliveries.pending) {
      final target = delivery.message.target;
      final chat = (target.channel, target.chatId);
      if (seen.contains(chat)) continue;
      if (now.difference(delivery.createdAt) >= _staleAfter) {
        _fail(
          delivery,
          DeliveryStatus.failed,
          delivery.error ??
              _kernel.say('It could not be sent within 24 hours.'),
        );
        continue;
      }
      seen.add(chat);
      if (_active.containsKey(chat)) continue;
      if (!hub.canSend(target.channel)) {
        _fate.waits(delivery);
        continue;
      }
      final busy = _active.keys.where((key) => key.$1 == target.channel).length;
      if (busy >= _maxPerChannel) continue;
      final at = delivery.nextAttemptAt ?? now;
      if (at.isAfter(now)) {
        if (next == null || at.isBefore(next)) next = at;
      } else if (_active.length < _maxParallel) {
        _start(hub, delivery, chat);
      }
    }
    if (next != null) _timer = Timer(next.difference(now), flush);
    if (_active.isEmpty) unawaited(_releaseLease());
  }

  ChannelHub? _followHub() {
    final hub = _kernel.channels;
    if (!identical(hub, _hub)) {
      unawaited(_hubChanges?.cancel());
      _hub = hub;
      _hubChanges = hub?.changes.listen((_) => flush());
    }
    return hub;
  }

  void _start(ChannelHub hub, Delivery delivery, (String, String) chat) {
    final store = _kernel.store;
    store.durable(
      () => store.deliveries.markSending(delivery.id, now: _kernel.now),
    );
    final cancel = CancelToken();
    final end = _send(hub, delivery, cancel).whenComplete(() {
      _active.remove(chat);
      flush();
    });
    _active[chat] = (id: delivery.id, cancel: cancel, end: end);
  }

  Future<void> _send(
    ChannelHub hub,
    Delivery delivery,
    CancelToken cancel,
  ) async {
    await (_lease ??= _acquireLease());
    SendOutcome outcome;
    try {
      // A channel may answer with a future of one kind of outcome, which would
      // not take another one from `timeout`.
      outcome = await Future<SendOutcome>(
        () async => hub.send(delivery.message, cancel: cancel),
      ).timeout(sendTimeout);
    } on TimeoutException {
      cancel.cancel('timeout');
      outcome = SendUncertain(_kernel.say('The messenger did not answer.'));
    } on Exception catch (error, stack) {
      // Nobody knows how far it got.
      _log.severe('A channel failed to send', error.runtimeType, stack);
      outcome = SendUncertain(
        _kernel.say('The messenger had an unexpected problem.'),
      );
    } finally {
      cancel.dispose();
    }
    if (_isAbandoned) return;
    try {
      _settle(hub, delivery, outcome);
    } on Exception catch (error, stack) {
      // It stays `sending`, so the next start reports it as unknown.
      _log.severe('An outcome could not be stored', error.runtimeType, stack);
    }
  }

  void _settle(ChannelHub hub, Delivery delivery, SendOutcome outcome) {
    final store = _kernel.store.deliveries;
    final now = _kernel.now;
    // The user may have discarded it meanwhile.
    final current = store.find(delivery.id);
    if (current == null) return;
    switch (outcome) {
      case SendSucceeded(:final externalIds):
        store.finish(
          current.id,
          DeliveryStatus.sent,
          now: now,
          externalIds: externalIds,
        );
        _fate.arrived(current);
        _notices.arrived(current);
        _awaited.remove(current.id)?.complete(store.find(current.id));
      case SendRefused(:final reason):
        _fail(current, DeliveryStatus.failed, reason);
      case SendUncertain(:final reason):
        _fail(current, DeliveryStatus.unknown, reason);
      case SendDeferred(:final reason, :final retryAfter):
        final isOnline =
            _isStarted && hub.canSend(delivery.message.target.channel);
        if (!isOnline || retryAfter != null) {
          final wait = !isOnline
              ? Duration.zero
              : retryAfter! > _longestRateLimit
              ? _longestRateLimit
              : retryAfter < const Duration(seconds: 1)
              ? const Duration(seconds: 1)
              : retryAfter;
          store.postpone(
            current.id,
            until: now.add(wait),
            now: now,
            error: reason,
            countsAttempt: false,
          );
        } else if (current.attempts >= maxAttempts) {
          _fail(current, DeliveryStatus.failed, reason);
        } else {
          store.postpone(
            current.id,
            until: now.add(_retryDelays[current.attempts - 1]),
            now: now,
            error: reason,
          );
        }
    }
  }

  void _fail(Delivery delivery, DeliveryStatus status, String reason) {
    _kernel.store.deliveries.finish(
      delivery.id,
      status,
      now: _kernel.now,
      error: reason,
    );
    _log.warning(
      'A message to ${delivery.message.target.channel} ended as '
      '${status.name}.',
    );
    _tell(delivery, status, reason);
  }

  void _tell(Delivery delivery, DeliveryStatus status, String reason) {
    final store = _kernel.store.deliveries;
    _awaited.remove(delivery.id)?.complete(store.find(delivery.id));
    final change = delivery.message.change;
    // Nothing depends on a sign, so nobody has to decide about one either.
    if (change?.act == MessageAct.react) return store.delete(delivery.id);
    _fate.failed(delivery, status, reason);
    _changed(delivery);
    _notices.show(delivery, status, reason, agentId: _agentOf(delivery));
  }

  String _agentOf(Delivery? delivery) =>
      switch (delivery?.sessionId) {
        final id? => _kernel.store.sessions.find(id)?.agentId,
        null => null,
      } ??
      _kernel.agents.defaultAgent.id;

  void _changed(Delivery? delivery) => _kernel.changed(
    Catalog.channels,
    agentId: _agentOf(delivery),
    sessionId: delivery?.sessionId,
  );

  /// Sending works without a lease too, only not for long in the background.
  Future<WorkLease?> _acquireLease() async {
    try {
      return await _kernel.host.leases.acquire(WorkKind.transfer);
    } on Exception catch (error) {
      _log.warning('No lease for sending: ${error.runtimeType}');
      return null;
    }
  }

  Future<void> _releaseLease() async {
    final lease = _lease;
    _lease = null;
    await (await lease)?.release();
  }
}
