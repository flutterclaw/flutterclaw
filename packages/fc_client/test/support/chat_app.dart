import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_client/src/ports/outbox.dart' show unbornPrefix;
import 'package:fc_client/src/store/client_db.dart';
import 'package:fc_client/src/store/kept_files.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../hermes/support/fake_ports.dart' show FakeKeys;
import '../hermes/support/rig.dart' show until;

/// The app with its real disk and one server, which it talks to in memory.
final class ChatApp {
  ChatApp({required this._dial, required this._requester}) {
    addTearDown(_close);
  }

  final Future<MessageSocket> Function(CancelToken cancel) _dial;
  final HttpRequester _requester;
  final Directory _directory = Directory.systemTemp.createTempSync('fc_chat');
  late final ClientDb _db = ClientDb.open('${_directory.path}/client.db');
  late final KeptFiles _files = KeptFiles('${_directory.path}/files');

  late SqliteMemory memory;
  late SqliteOutbox outbox;
  late HermesMachine machine;

  /// The name of the chat that was begun last, before the machine had it.
  late ChatRef lastRef;

  void start() {
    memory = SqliteMemory(_db, files: _files, delay: Duration.zero);
    outbox = SqliteOutbox(_db, files: _files, onBorn: memory.adopt);
    machine = HermesMachine.phone(
      MachineRecord(
        id: 'phone',
        kind: MachineKind.phone,
        address: 'memory:',
        addedAt: DateTime.utc(2026),
      ),
      MachineContext(
        keys: FakeKeys(),
        memory: memory,
        outbox: outbox,
        deviceName: 'Test phone',
        appVersion: '2.0.0',
        isAndroid: true,
      ),
      dial: _dial,
      requester: _requester,
    )..wake();
  }

  Future<void> connected() => until(() => machine.link.value is LinkUp);

  /// Ends without a warning, and starts again.
  Future<void> restart() async {
    await _end();
    start();
  }

  Future<void> _end() async {
    await machine.close();
    outbox.close();
    memory.flush();
  }

  ChatHandle newChat() {
    lastRef = ChatRef(
      machineId: 'phone',
      agentId: 'default',
      chatId: '$unbornPrefix${newUuid()}',
    );
    return openChat(lastRef);
  }

  ChatHandle openChat(ChatRef ref) {
    final chat = machine.openChat(ref.agentId, ref.chatId);
    addTearDown(chat.close);
    return chat;
  }

  Future<void> _close() async {
    await _end();
    _db.close();
    _directory.deleteSync(recursive: true);
  }
}
