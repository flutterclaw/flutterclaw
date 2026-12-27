import 'dart:async';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/live.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/ports/key_store.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';

final class FakeKeys implements KeyStore {
  final Map<String, String> entries = {};

  @override
  Future<String?> read(String name) async => entries[name];

  @override
  Future<void> write(String name, String value) async => entries[name] = value;

  @override
  Future<void> delete(String name) async => entries.remove(name);
}

/// Remembers facts and chat rows in memory. Pages and drafts are not needed
/// by what is tested here.
final class FakeMemory implements ClientMemory {
  final Map<(String, String), JsonMap> facts = {};
  final Map<ChatRef, ChatSummary> rows = {};
  final Set<ChatRef> forgotten = {};

  @override
  JsonMap? fact(String machineId, String name) => facts[(machineId, name)];

  @override
  void setFact(String machineId, String name, JsonMap? value) {
    if (value == null) {
      facts.remove((machineId, name));
    } else {
      facts[(machineId, name)] = value;
    }
  }

  @override
  List<ChatSummary> chats(
    String machineId,
    ChatFilter filter, {
    int limit = 50,
  }) => [
    for (final row in rows.values)
      if (row.ref.machineId == machineId &&
          (filter.agentId == null || row.ref.agentId == filter.agentId) &&
          row.isArchived == filter.archived &&
          filter.query.isEmpty)
        row,
  ].take(limit).toList();

  @override
  void saveChats(String machineId, List<ChatSummary> chats) {
    for (final row in chats) {
      rows[row.ref] = row;
    }
  }

  @override
  void forgetRow(ChatRef ref) => rows.remove(ref);

  @override
  void forgetChat(ChatRef ref) {
    rows.remove(ref);
    forgotten.add(ref);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

/// An outbox that only keeps what it is told.
final class FakeOutbox implements Outbox {
  final Map<String, ChatSender> senders = {};
  final LiveValue<List<ChatRef>> unbornChats = LiveValue(const []);
  final Map<ChatRef, LiveValue<List<Outgoing>>> messages = {};
  int attaches = 0;
  int detaches = 0;

  @override
  void attach(String machineId, ChatSender sender) {
    attaches++;
    senders[machineId] = sender;
  }

  @override
  void detach(String machineId) {
    detaches++;
    senders.remove(machineId);
  }

  @override
  Live<List<Outgoing>> of(ChatRef chat) =>
      messages.putIfAbsent(chat, () => LiveValue(const []));

  @override
  Live<List<ChatRef>> unborn(String machineId) => unbornChats;

  @override
  Live<ChatRef> refOf(ChatRef chat) => LiveValue(chat);

  @override
  Outgoing add(ChatRef chat, ChatMessage message, {required SendMode mode}) {
    final outgoing = Outgoing(
      id: 'message-${messages.length}',
      chat: chat,
      message: message,
      mode: mode,
      createdAt: DateTime.utc(2026),
      state: const Sending(),
    );
    (of(chat) as LiveValue<List<Outgoing>>).value = [outgoing];
    return outgoing;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}
