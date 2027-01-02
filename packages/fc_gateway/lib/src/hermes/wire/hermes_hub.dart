import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../auth/client_record.dart';
import '../../context.dart';
import '../../server/request.dart';
import '../encode/names.dart';
import '../encode/skin.dart';
import 'event_publisher.dart';
import 'global_news.dart';
import 'hermes_connection.dart';
import 'method_table.dart';
import 'question_desk.dart';
import 'wire_frame.dart';

/// Everything the connections of this protocol share.
final class HermesHub {
  HermesHub(this.context, this.methods);

  final GatewayContext context;
  final MethodTable methods;

  /// New at every start of the gateway. A client that knows another one has
  /// lost its place.
  final String epoch = newUuidHex();

  late final EventPublisher publisher = EventPublisher(
    context.runtime,
    context.clock,
  );
  late final GlobalNews _news = GlobalNews(epoch: epoch, send: _broadcast);
  final Set<HermesConnection> _connections = {};
  StreamSubscription<RuntimeEvent>? _events;
  bool _isClosed = false;

  QuestionDesk get questions => publisher.questions;

  /// Speaks with a client that has signed in. [profile] is the agent it works
  /// with unless it names another one.
  void connect(
    MessageSocket socket,
    Caller caller, {
    required Peer peer,
    String? profile,
  }) {
    if (_isClosed) {
      unawaited(socket.close(1012, 'service restart'));
      return;
    }
    // From the first client on, for good: clients come back, and want to know
    // what they missed.
    _events ??= context.runtime.events.listen(_onEvent);
    final connection = HermesConnection(
      this,
      socket,
      caller,
      peer: peer,
      profile: profile,
    );
    _connections.add(connection);
    context.connections.add(connection);
    connection.start(readyFrame());
  }

  /// To be called by a connection that ended.
  void left(HermesConnection connection) {
    if (_connections.remove(connection)) {
      context.connections.remove(connection);
    }
  }

  void _onEvent(RuntimeEvent event) {
    publisher.publish(event);
    _news.note(event, isHeard: _connections.isNotEmpty);
  }

  bool _broadcast(String type, JsonMap payload) {
    if (_connections.isEmpty) return false;
    final frame = WireFrame.json({
      'jsonrpc': '2.0',
      'method': 'event',
      'params': {'type': type, 'session_id': '', 'payload': payload},
    });
    for (final connection in _connections.toList()) {
      connection.deliver(frame);
    }
    return true;
  }

  /// The first frame of every connection.
  WireFrame readyFrame() => WireFrame.json({
    'jsonrpc': '2.0',
    'method': 'event',
    'params': {
      'type': 'gateway.ready',
      'payload': {
        'skin': skin,
        'skin_etag': skinEtag,
        // All agents of the phone look the same.
        'skin_profile': rootProfile,
        'profile_skins': const <String, Object?>{},
        'change_events': true,
        'heartbeat': true,
        'replay_epoch': epoch,
        'resumed_handshake': true,
        'session_authority': true,
        'reply_surface': true,
        'hud_origin': true,
        'replay_paging': true,
        'automatic_turns': true,
      },
    },
  });

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _news.close();
    await _events?.cancel();
    await Future.wait([
      for (final connection in _connections.toList())
        connection.close(1012, 'service restart'),
    ]);
    publisher.close();
  }
}
