import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/connection_status.dart';
import '../connection/gateway_link.dart';
import '../connection/openclaw_connection.dart';
import '../connection/profile.dart';
import '../models/hello.dart';
import '../wire/errors.dart';
import '../wire/timers.dart';
import 'invoke_dispatcher.dart';
import 'node_error.dart';
import 'node_handlers.dart';
import 'node_operation.dart';

final _log = Logger('openclaw.node');

/// This phone as a node of an OpenClaw gateway: its agents can use what
/// [handlers] offer.
///
/// Wraps a connection in the node role. It neither starts nor closes that
/// connection.
final class OpenClawNode {
  OpenClawNode(
    this.connection, {
    required this.platform,
    required this.handlers,
    this._isForeground = true,
    Clock clock = const SystemClock(),
    TimerFactory timers = systemTimer,
  }) {
    if (connection.profile is! NodeProfile) {
      throw ArgumentError.value(connection.profile.role, 'role');
    }
    _dispatcher = InvokeDispatcher(_execute, clock: clock, timers: timers);
    _subscriptions = [
      connection.events.listen(_onEvent),
      connection.statusChanges.listen((status) {
        if (status is ConnectionReady) unawaited(_drainQueue());
      }),
    ];
  }

  static const _tooLarge = 'PAYLOAD_TOO_LARGE';

  final OpenClawConnection connection;
  final NodePlatform platform;
  final NodeHandlers handlers;
  late final InvokeDispatcher _dispatcher;
  late final List<StreamSubscription<Object?>> _subscriptions;
  bool _isForeground;
  bool _isDraining = false;
  bool _mustDrainAgain = false;
  bool _isClosed = false;

  /// Ids of recent requests, oldest first. Each gets one answer.
  final Set<String> _seen = {};

  /// Queued actions that ran but whose acknowledgement got lost.
  final Set<String> _unacknowledged = {};

  bool get isForeground => _isForeground;

  /// Tells the node whether the app is on screen. Leaving the screen stops
  /// commands that need it; coming back runs those that have waited for it.
  set isForeground(bool value) {
    if (value == _isForeground) return;
    _isForeground = value;
    if (value) {
      unawaited(_drainQueue());
    } else {
      _dispatcher.interrupt(_needsForeground, _backgroundError);
    }
  }

  /// Declares the handlers and [permissions] anew after a setting or a system
  /// permission changed. Connects again only if the gateway would see a
  /// difference; widening the offer needs its owner's approval.
  void updateDeclaration({
    Map<String, bool> permissions = const {},
    List<String> extraCaps = const [],
  }) {
    final profile = handlers.profile(
      platform,
      permissions: permissions,
      extraCaps: extraCaps,
    );
    final current = connection.profile;
    if (current is NodeProfile && current.declaresSameAs(profile)) return;
    connection.useProfile(profile);
  }

  /// Tells the gateway that the phone goes to sleep now, so that its people and
  /// agents see since when it is away. Without this they see when it came.
  /// Returns whether the gateway wrote it down within [timeout].
  Future<bool> goesToSleep({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    try {
      final answer = await connection.request(
        'node.event',
        params: {
          'event': 'node.presence.alive',
          'payloadJSON': jsonEncode({'trigger': 'background'}),
        },
        timeout: timeout,
      );
      return answer.flag('handled');
    } on OpenClawException catch (error) {
      _log.info('The gateway was not told about the sleep: $error');
      return false;
    }
  }

  /// Cancels everything that runs; the connection stays as it is.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _dispatcher.close();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }

  void _onEvent(LinkEvent received) {
    final data = received.event.data;
    switch (received.event.name) {
      case 'node.invoke.request':
        unawaited(_answer(data, received.epoch));
      case 'node.invoke.cancel':
        final id = data.text('invokeId');
        if (id != null) _dispatcher.cancel(id);
    }
  }

  Future<void> _answer(JsonMap request, int epoch) async {
    final id = request.text('id');
    final command = request.text('command');
    if (id == null || command == null) {
      _log.warning('Skipped an invocation without id or command');
      return;
    }
    if (!_seen.add(id)) return;
    if (_seen.length > 500) _seen.remove(_seen.first);
    final nodeId = request.text('nodeId') ?? connection.identity.deviceId;
    final params = _paramsOf(request);
    final timeoutMs = request.integer('timeoutMs') ?? 30000;
    final result = params == null
        ? const NodeFailure(
            NodeCommandException.invalid('paramsJSON must be a JSON object'),
          )
        : await _dispatcher.run(
            id: id,
            command: command,
            params: params,
            idempotencyKey: request.str('idempotencyKey') ?? '',
            timeout: Duration(milliseconds: timeoutMs < 0 ? 0 : timeoutMs),
            sessionKey: request.text('sessionKey'),
          );
    if (result == null || _isClosed) return;
    await _sendResult(id, nodeId, result, epoch);
  }

  /// Null if there are parameters that are not an object.
  static JsonMap? _paramsOf(JsonMap request) {
    final text = request.text('paramsJSON');
    if (text != null) {
      return text.trim() == 'null' ? const {} : tryDecodeJsonObject(text);
    }
    return request.object('params') ?? const {};
  }

  Future<void> _sendResult(
    String id,
    String nodeId,
    NodeResult result,
    int epoch,
  ) async {
    try {
      // Only the connection that asked may answer. If it is gone, the gateway
      // has already given up on this id.
      await connection.request(
        'node.invoke.result',
        params: {'id': id, 'nodeId': nodeId, ..._encode(result)},
        epoch: epoch,
      );
    } on RequestTooLarge catch (error) {
      if (result case NodeFailure(error: NodeCommandException(:final code))
          when code == _tooLarge) {
        _log.warning('The gateway accepts no answer at all: $error');
        return;
      }
      await _sendResult(
        id,
        nodeId,
        NodeFailure(
          NodeCommandException(
            _tooLarge,
            'the result has ${error.bytes} bytes; the limit is ${error.limit}',
          ),
        ),
        epoch,
      );
    } on NotConnected {
      _log.info('The connection ended before a result was delivered');
    } on OpenClawException catch (error) {
      _log.warning('Delivering a result failed: $error');
    }
  }

  JsonMap _encode(NodeResult result) => switch (result) {
    NodeSuccess(:final payloadJson) => {
      'ok': true,
      'payloadJSON': ?payloadJson,
    },
    NodeFailure(:final error) => {
      'ok': false,
      'error': {
        'code': error.code,
        'message': error.message,
        // Older gateways refuse the unknown member and with it the answer.
        if (connection.hello?.understandsPermissionErrors ?? false)
          'details': ?error.details,
      },
    },
  };

  bool _needsForeground(String command) =>
      handlers.needsForeground(command, platform);

  NodeCommandException get _backgroundError => NodeCommandException(
    'NODE_BACKGROUND_UNAVAILABLE',
    platform == NodePlatform.ios
        ? 'camera/screen/talk commands require foreground'
        : 'command requires foreground',
  );

  Future<JsonMap?> _execute(NodeInvocation invocation) {
    if (!handlers.offers(invocation.command)) {
      throw const NodeCommandException.invalid('unknown command');
    }
    if (!_isForeground && _needsForeground(invocation.command)) {
      throw _backgroundError;
    }
    return handlers.run(invocation);
  }

  /// Runs the commands that the gateway kept for the foreground. It does so
  /// for iOS only.
  Future<void> _drainQueue() async {
    if (platform != NodePlatform.ios || _isClosed) return;
    if (!_isForeground || connection.hello == null) return;
    if (_isDraining) {
      _mustDrainAgain = true;
      return;
    }
    _isDraining = true;
    try {
      final answer = await connection.request(
        'node.pending.pull',
        params: const {},
      );
      for (final action in answer.objects('actions')) {
        if (!_isForeground || _isClosed) break;
        await _runQueued(action);
      }
    } on OpenClawException catch (error) {
      _log.info('Reading the queue of commands failed: $error');
    } finally {
      _isDraining = false;
    }
    if (_mustDrainAgain) {
      _mustDrainAgain = false;
      await _drainQueue();
    }
  }

  Future<void> _runQueued(JsonMap action) async {
    final id = action.text('id');
    final command = action.text('command');
    if (id == null || command == null) return;
    if (_unacknowledged.add(id)) {
      final result = await _dispatcher.run(
        id: 'queued:$id',
        command: command,
        params: tryDecodeJsonObject(action.str('paramsJSON')) ?? const {},
        idempotencyKey: 'queued:$id',
        timeout: const Duration(minutes: 2),
        isDelayed: true,
      );
      // The node was closed before the command ended.
      if (result == null) return;
      if (result case NodeFailure(:final error)) {
        // Interrupted by the background again: leave it in the queue.
        if (error.code == _backgroundError.code) {
          _unacknowledged.remove(id);
          return;
        }
        _log.info('A queued $command failed: ${error.code}');
      }
    }
    await connection.request(
      'node.pending.ack',
      params: {
        'ids': [id],
      },
    );
    _unacknowledged.remove(id);
  }
}

extension on GatewayHello {
  bool get understandsPermissionErrors =>
      capabilities.contains('node-permission-errors');
}
