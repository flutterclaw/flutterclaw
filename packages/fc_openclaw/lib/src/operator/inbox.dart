import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/connection_status.dart';
import '../connection/openclaw_connection.dart';
import '../connection/profile.dart';
import '../models/approval.dart';
import '../models/question.dart';
import '../wire/errors.dart';
import '../wire/frames.dart';
import '../wire/timers.dart';

final _log = Logger('openclaw.inbox');

/// Requests that wait for the user, kept complete across interruptions.
///
/// Loaded again with every connection, then updated by events. An entry leaves
/// when it is answered here or elsewhere, or when it expires.
abstract base class Inbox<T extends Object> {
  Inbox(this._connection, {required this._scope, this._timers = systemTimer}) {
    _subscriptions = [
      _connection.events.listen((e) => _onEvent(e.event)),
      _connection.statusChanges.listen((status) {
        if (status is ConnectionReady) unawaited(_load());
      }),
    ];
    if (_connection.hello != null) unawaited(_load());
  }

  final OpenClawConnection _connection;
  final String _scope;
  final TimerFactory _timers;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final StreamController<List<T>> _changes = StreamController.broadcast();
  final Map<String, T> _pending = {};

  /// Answered while the list was being loaded, so that a list made before the
  /// answer does not bring them back. Null while nothing is loading.
  Set<String>? _resolvedMeanwhile;
  Timer? _expiry;
  bool _isClosed = false;

  /// What waits now, oldest first.
  List<T> get pending =>
      List.unmodifiable(_pending.values.toList()..sort(_compareAge));

  /// [pending] after every change.
  Stream<List<T>> get changes => _changes.stream;

  String idOf(T item);

  /// By the gateway's clock, like [expiryOf].
  DateTime? createdAt(T item);

  DateTime? expiryOf(T item);

  /// Asks the gateway for everything that waits.
  Future<List<T>> fetch();

  /// The item announced by [event], or null for other events.
  T? requestedBy(GatewayEvent event);

  /// The id of the item that [event] settles, or null for other events.
  String? resolvedBy(GatewayEvent event);

  /// Takes an item out after this client has answered it.
  void settled(String id) => _remove(id);

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _expiry?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _changes.close();
  }

  Future<void> _load() async {
    final granted = _connection.hello?.auth.scopes ?? const [];
    if (granted.isNotEmpty && !OperatorScope.covers(granted, _scope)) return;
    final epoch = _connection.epoch;
    final resolved = _resolvedMeanwhile = {};
    final before = {..._pending.keys};
    try {
      final items = await fetch();
      if (_isClosed || epoch != _connection.epoch) return;
      // Whatever arrived by event since the request went out stays.
      _pending.removeWhere((id, _) => before.contains(id));
      for (final item in items) {
        if (!resolved.contains(idOf(item))) _pending[idOf(item)] = item;
      }
      _changed();
    } on OpenClawException catch (error) {
      if (error is! NotConnected) _log.warning('Loading failed: $error');
    } finally {
      if (identical(_resolvedMeanwhile, resolved)) _resolvedMeanwhile = null;
    }
  }

  void _onEvent(GatewayEvent event) {
    if (requestedBy(event) case final item?) {
      _pending[idOf(item)] = item;
      _changed();
    } else if (resolvedBy(event) case final id?) {
      _remove(id);
    }
  }

  void _remove(String id) {
    _resolvedMeanwhile?.add(id);
    if (_pending.remove(id) != null) _changed();
  }

  int _compareAge(T a, T b) {
    int age(T item) => createdAt(item)?.millisecondsSinceEpoch ?? 0;
    final byAge = age(a).compareTo(age(b));
    // Ids settle ties, so that a list on screen stands still.
    return byAge != 0 ? byAge : idOf(a).compareTo(idOf(b));
  }

  void _changed() {
    if (_isClosed) return;
    _expiry?.cancel();
    final now = _connection.gatewayTime;
    _pending.removeWhere((_, item) => !(expiryOf(item)?.isAfter(now) ?? true));
    DateTime? next;
    for (final item in _pending.values) {
      final end = expiryOf(item);
      if (end != null && (next == null || end.isBefore(next))) next = end;
    }
    _expiry = next == null ? null : _timers(next.difference(now), _changed);
    _changes.add(pending);
  }
}

/// Approval requests of agents, plugins and the gateway itself.
final class ApprovalInbox extends Inbox<ApprovalRequest> {
  ApprovalInbox(super._connection, {super.timers})
    : super(scope: OperatorScope.approvals);

  @override
  String idOf(ApprovalRequest item) => item.id;

  @override
  DateTime? createdAt(ApprovalRequest item) => item.createdAt;

  @override
  DateTime? expiryOf(ApprovalRequest item) => item.expiresAt;

  @override
  Future<List<ApprovalRequest>> fetch() async {
    final lists = await Future.wait([
      for (final kind in ApprovalKind.values)
        if (_connection.hello?.offers('${kind.prefix}.approval.list') ?? false)
          _fetchKind(kind),
    ]);
    return lists.expand((l) => l).toList();
  }

  Future<List<ApprovalRequest>> _fetchKind(ApprovalKind kind) async {
    try {
      final answer = await _connection.requestValue(
        '${kind.prefix}.approval.list',
        params: const {},
        isIdempotent: true,
      );
      return [
        if (answer is List)
          for (final item in answer)
            ?ApprovalRequest.tryParse(asJsonMap(item) ?? const {}, kind),
      ];
    } on NotConnected {
      rethrow;
    } on OpenClawException catch (error) {
      // Must not hide the requests of the other kinds.
      _log.warning('Loading one kind failed: $error');
      return [
        for (final known in pending)
          if (known.kind == kind) known,
      ];
    }
  }

  @override
  ApprovalRequest? requestedBy(GatewayEvent event) {
    for (final kind in ApprovalKind.values) {
      if (event.name == '${kind.prefix}.approval.requested') {
        return ApprovalRequest.tryParse(event.data, kind);
      }
    }
    return null;
  }

  @override
  String? resolvedBy(GatewayEvent event) =>
      ApprovalKind.values.any(
        (kind) => event.name == '${kind.prefix}.approval.resolved',
      )
      ? event.data.text('id')
      : null;

  /// Answers [request]. If somebody else was faster, the gateway refuses with
  /// [GatewayRejected] and the request leaves the inbox all the same.
  Future<void> resolve(
    ApprovalRequest request,
    ApprovalDecision decision,
  ) async {
    if (!request.decisions.contains(decision)) {
      throw ArgumentError.value(decision, 'decision', 'is not offered');
    }
    final (method, extra) = switch (request.kind) {
      // The youngest kind has no method of its own, only the one for all kinds.
      ApprovalKind.systemAgent => (
        'approval.resolve',
        const {'kind': 'system-agent'},
      ),
      final kind => (
        '${kind.prefix}.approval.resolve',
        const <String, Object?>{},
      ),
    };
    try {
      final answer = await _connection.request(
        method,
        params: {'id': request.id, 'decision': decision.wire, ...extra},
      );
      // The method for all kinds does not refuse what is settled.
      if (answer['applied'] == false) {
        throw GatewayRejected(
          method,
          const GatewayError(
            code: 'INVALID_REQUEST',
            message: 'The approval is already resolved',
          ),
        );
      }
    } on GatewayRejected catch (error) {
      if (_isGone(error.error)) settled(request.id);
      rethrow;
    }
    settled(request.id);
  }
}

/// Questions of agents.
final class QuestionInbox extends Inbox<QuestionRequest> {
  QuestionInbox(super._connection, {super.timers})
    : super(scope: OperatorScope.questions);

  @override
  String idOf(QuestionRequest item) => item.id;

  @override
  DateTime? createdAt(QuestionRequest item) => item.createdAt;

  @override
  DateTime? expiryOf(QuestionRequest item) => item.expiresAt;

  @override
  Future<List<QuestionRequest>> fetch() async {
    if (!(_connection.hello?.offers('question.list') ?? false)) return const [];
    final answer = await _connection.request(
      'question.list',
      params: const {},
      isIdempotent: true,
    );
    return [
      for (final item in answer.objects('questions'))
        if (QuestionRequest.tryParse(item) case final question?
            when question.isPending)
          question,
    ];
  }

  @override
  QuestionRequest? requestedBy(GatewayEvent event) =>
      event.name == 'question.requested'
      ? QuestionRequest.tryParse(event.data)
      : null;

  @override
  String? resolvedBy(GatewayEvent event) =>
      event.name == 'question.resolved' ? event.data.text('id') : null;

  /// Answers every question of [request]: question ids to the chosen values or
  /// the text typed.
  Future<void> answer(
    QuestionRequest request,
    Map<String, List<String>> answers,
  ) => _resolve(request, {
    'id': request.id,
    'answers': {'answers': answers},
  });

  /// Lets the agent go on without an answer.
  Future<void> dismiss(QuestionRequest request) =>
      _resolve(request, {'id': request.id, 'cancel': true});

  Future<void> _resolve(QuestionRequest request, JsonMap params) async {
    try {
      await _connection.request('question.resolve', params: params);
    } on GatewayRejected catch (error) {
      if (_isGone(error.error)) settled(request.id);
      rethrow;
    }
    settled(request.id);
  }
}

/// Whether [error] says that a request is answered, expired or unknown.
bool _isGone(GatewayError error) {
  final text = '${error.detailCode} ${error.message}'.toLowerCase();
  return const [
    'not_found',
    'not found',
    'unknown or expired',
    'already',
    'expired',
  ].any(text.contains);
}
