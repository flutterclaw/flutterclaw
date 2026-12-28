import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../../support/chat_app.dart';

export '../../support/viewer.dart';

/// The app of a phone with the gateway and the runtime it really uses. Only the
/// model is scripted.
final class PhoneRig {
  PhoneRig._(this.phone);

  static Future<PhoneRig> open({JsonMap config = const {}}) async {
    final rig = PhoneRig._(
      await TestRuntime.open(tearDown: addTearDown, config: config),
    ).._serve();
    addTearDown(() => rig._gateway.close());
    rig._app.start();
    await rig.connected();
    return rig;
  }

  final TestRuntime phone;
  late ClawGateway _gateway;
  late final _Requester _requester = _Requester(() => _gateway);
  late final ChatApp _app = ChatApp(
    dial: (_) async {
      if (isCut) throw const SocketException('Nobody answers');
      final socket = _gateway.connectApp();
      return _socket = isOlder ? _OlderSocket(socket) : socket;
    },
    requester: _requester,
  );
  MessageSocket? _socket;

  /// Whether the next connection is to a gateway that cannot let a waiting
  /// message go next.
  bool isOlder = false;

  /// While this is set nobody answers.
  bool isCut = false;

  ScriptedModel get model => phone.model;
  SqliteMemory get memory => _app.memory;
  SqliteOutbox get outbox => _app.outbox;
  HermesMachine get machine => _app.machine;
  ChatRef get lastRef => _app.lastRef;

  void _serve() => _gateway = ClawGateway(
    runtime: phone.runtime,
    clients: ClientStore(GatewayDb.memory()),
  );

  /// Ends the app without a warning, and starts it again.
  Future<void> restartApp() async {
    await _app.restart();
    if (!isCut) await connected();
  }

  /// Kills the runtime with everything that is not on disk, and starts it again.
  Future<void> crashServer() async {
    await _gateway.close();
    await phone.crash();
    _serve();
    await drop();
  }

  /// Breaks the connection. The next one follows at once, unless [isCut].
  Future<void> drop() async {
    await _socket?.close(1006);
    machine.retry();
    if (!isCut) await connected();
  }

  Future<void> connected() => _app.connected();

  ChatHandle newChat() => _app.newChat();
  ChatHandle openChat(ChatRef ref) => _app.openChat(ref);

  /// Opens a chat in another app that has never seen it.
  Future<ChatHandle> openElsewhere(ChatRef ref) async {
    final other = ChatApp(
      dial: (_) async => _gateway.connectApp(),
      requester: _requester,
    )..start();
    await other.connected();
    return other.openChat(ref);
  }
}

final class _Requester implements HttpRequester {
  _Requester(this._gateway);

  final ClawGateway Function() _gateway;

  @override
  Future<HttpReply> send(HttpCall call) => _gateway().callFromApp(call);

  @override
  void close() {}
}

/// Hides from the app that a waiting message can go next.
final class _OlderSocket implements MessageSocket {
  _OlderSocket(this._socket);

  final MessageSocket _socket;

  @override
  Stream<String> get messages => _socket.messages.map(
    (message) =>
        message.replaceAll('"controls":["send_next"]', '"controls":[]'),
  );

  @override
  Future<SocketClose> get done => _socket.done;

  @override
  bool get isOpen => _socket.isOpen;

  @override
  String? get protocol => _socket.protocol;

  @override
  void send(String message) => _socket.send(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) =>
      _socket.close(code, reason);
}
