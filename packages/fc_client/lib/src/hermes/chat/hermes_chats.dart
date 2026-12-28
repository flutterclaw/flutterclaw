import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../../api/agents.dart';
import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/live.dart';
import '../../ports/memory.dart';
import '../../ports/outbox.dart';
import '../asks/ask_book.dart';
import '../chats/chat_directory.dart';
import '../line.dart';
import '../machine_chats.dart';
import 'chat_choices.dart';
import 'handovers.dart';
import 'hermes_chat.dart';
import 'hermes_chat_handle.dart';
import 'hermes_sender.dart';
import 'side_requests.dart';

/// The open chats of a Hermes machine.
final class HermesChats implements MachineChats {
  HermesChats({
    required String machineId,
    required HermesLine line,
    required AskBook asks,
    required ClientMemory memory,
    required Outbox outbox,
    required ChatDirectory directory,
    required Live<List<AgentSummary>> agents,
    required Clock clock,
  }) : _around = (
         machineId: machineId,
         line: line,
         asks: asks,
         memory: memory,
         outbox: outbox,
         choices: ChatChoices(memory, machineId),
         handovers: Handovers(memory, machineId),
         directory: directory,
         sides: SideRequests(line, clock),
         clock: clock,
       ) {
    directory.openChats = () => [
      for (final chat in _holders.keys)
        if (!chat.ref.isUnborn) chat.ref,
    ];
    final connection = line.connection;
    _subscriptions = [
      directory.store.changes.listen((changed) {
        for (final chat in _holders.keys) {
          if (changed.contains(chat.ref)) chat.view.show();
        }
      }),
      agents.changes.listen((all) {
        for (final chat in _holders.keys) {
          chat.takeAgents(all);
        }
      }),
      connection.frames.listen((frame) {
        for (final chat in _of(frame.sessionId)) {
          chat.receive(frame);
        }
      }),
      connection.states.listen((state) {
        for (final chat in [..._holders.keys]) {
          chat.connectionChanged(state);
        }
      }),
    ];
  }

  final ChatSurroundings _around;
  late final List<StreamSubscription<Object>> _subscriptions;

  /// How many handles each chat has. There are never more than a few chats, and
  /// one without a handle is about to be closed.
  final Map<HermesChat, int> _holders = {};

  @override
  late final ChatSender sender = HermesSender(
    _around,
    chatOf: (id) => _of(id).firstOrNull,
  );

  Iterable<HermesChat> _of(String? sessionId) =>
      _holders.keys.where((chat) => chat.ref.chatId == sessionId);

  @override
  ChatHandle open(ChatRef ref, AgentSummary agent) {
    final real = _around.outbox.refOf(ref).value;
    final chat =
        _of(real.chatId).firstOrNull ??
        _of(ref.chatId).firstOrNull ??
        HermesChat(_around, real, agent);
    _holders.update(chat, (count) => count + 1, ifAbsent: () => 1);
    _around.directory.readMissing();
    return HermesChatHandle(chat, onClosed: () => _release(chat));
  }

  void _release(HermesChat chat) {
    final left = _holders.update(chat, (count) => count - 1, ifAbsent: () => 0);
    if (left > 0) return;
    if (chat.hasUnread || chat.sides.isWaiting) {
      // The machine tells how something ended only to those who listen.
      unawaited(
        Future.wait([chat.readUnread(), chat.sides.settled()])
            .whenComplete(() => _letGo(chat)),
      );
    } else {
      _letGo(chat);
    }
  }

  void _letGo(HermesChat chat) {
    // Somebody may have opened it again meanwhile.
    if (_holders[chat] != 0) return;
    _holders.remove(chat);
    chat.close();
  }

  @override
  Future<void> close() async {
    for (final chat in _holders.keys) {
      chat.close();
    }
    _holders.clear();
    _around.sides.close();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}
