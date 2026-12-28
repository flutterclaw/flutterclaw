import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';

import '../../../support/chat_app.dart';
import '../../support/rig.dart' show until;
import 'chat_server.dart';

/// The app of a phone and a server of Hermes, which has one chat.
final class ChatRig {
  ChatRig._(this.server);

  static Future<ChatRig> open([ChatServer? server]) async {
    final rig = ChatRig._(server ?? ChatServer());
    rig.app.start();
    await rig.app.connected();
    return rig;
  }

  static const ChatRef ref = ChatRef(
    machineId: 'phone',
    agentId: 'default',
    chatId: ChatServer.id,
  );

  final ChatServer server;
  late final ChatApp app = ChatApp(dial: server.dial, requester: server);

  HermesMachine get machine => app.machine;

  /// Opens the chat of the server, and waits until it is up to date.
  Future<ChatHandle> chat() async {
    final chat = app.openChat(ref);
    await until(() => chat.timeline.value.state == TimelineState.current);
    return chat;
  }

  /// Breaks the connection, if there is one. The next one follows as soon as
  /// the phone knows it.
  Future<void> reconnect() async {
    await server.cut();
    await until(() => machine.link.value is! LinkUp);
    server.isCut = false;
    machine.retry();
    await app.connected();
  }
}
