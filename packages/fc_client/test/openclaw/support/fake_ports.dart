import 'dart:async';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/live.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/ports/key_store.dart';
import 'package:fc_client/src/ports/memory.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';

final class FakeKeys implements KeyStore {
  final Map<String, String> entries = {};

  /// For a keychain that takes its time.
  Future<void> Function(String name)? beforeWrite;

  @override
  Future<String?> read(String name) async => entries[name];

  @override
  Future<void> write(String name, String value) async {
    await beforeWrite?.call(name);
    entries[name] = value;
  }

  @override
  Future<void> delete(String name) async => entries.remove(name);
}

final class FakeMemory implements ClientMemory {
  final Map<String, JsonMap> facts = {};
  final Map<ChatRef, ChatSummary> known = {};
  final Map<ChatRef, RememberedPage> pages = {};
  final Map<ChatRef, ChatMessage> drafts = {};

  @override
  JsonMap? fact(String machineId, String name) => facts['$machineId/$name'];

  @override
  void setFact(String machineId, String name, JsonMap? value) => value == null
      ? facts.remove('$machineId/$name')
      : facts['$machineId/$name'] = value;

  @override
  List<ChatSummary> chats(
    String machineId,
    ChatFilter filter, {
    int limit = 50,
  }) => [...known.values.take(limit)];

  @override
  void saveChats(String machineId, List<ChatSummary> chats) {
    for (final chat in chats) {
      known[chat.ref] = chat;
    }
  }

  @override
  void forgetRow(ChatRef ref) => known.remove(ref);

  @override
  void forgetChat(ChatRef ref) {
    known.remove(ref);
    pages.remove(ref);
  }

  @override
  RememberedPage? page(ChatRef ref) => pages[ref];

  @override
  void savePage(ChatRef ref, RememberedPage page) => pages[ref] = page;

  @override
  ChatMessage? draft(ChatRef chat) => drafts[chat];

  @override
  void saveDraft(ChatRef chat, ChatMessage? draft) =>
      draft == null ? drafts.remove(chat) : drafts[chat] = draft;

  @override
  void forgetMachine(String machineId) {}
}

/// An outbox that hands messages over as soon as a sender is attached.
final class FakeOutbox implements Outbox {
  FakeOutbox(this._clock);

  final Clock _clock;
  ChatSender? sender;
  final List<String> events = [];
  final List<Object> failures = [];
  final Map<ChatRef, LiveValue<List<Outgoing>>> _lists = {};
  final Map<ChatRef, LiveValue<ChatRef>> _refs = {};
  final LiveValue<List<ChatRef>> _unborn = LiveValue(const []);
  int _next = 0;
  bool _isDraining = false;

  @override
  LiveValue<List<Outgoing>> of(ChatRef chat) =>
      _lists[_refs[chat]?.value ?? chat] ??= LiveValue(const []);

  @override
  LiveValue<ChatRef> refOf(ChatRef chat) => _refs[chat] ??= LiveValue(chat);

  @override
  Live<List<ChatRef>> unborn(String machineId) => _unborn;

  @override
  Outgoing add(ChatRef chat, ChatMessage message, {required SendMode mode}) {
    final real = _refs[chat]?.value ?? chat;
    final outgoing = Outgoing(
      id: 'out-${++_next}',
      chat: real,
      message: message,
      mode: mode,
      createdAt: _clock.now(),
      state: const WaitingForMachine(),
    );
    final list = of(real);
    list.value = [...list.value, outgoing];
    if (real.chatId.startsWith(unbornPrefix)) {
      _unborn.value = [..._unborn.value, real];
    }
    unawaited(drain());
    return outgoing;
  }

  Future<void> drain() async {
    final sender = this.sender;
    if (sender == null || _isDraining) return;
    _isDraining = true;
    try {
      while (this.sender != null) {
        final next = _lists.values
            .expand((l) => l.value)
            .where((o) => o.state is! NotSent)
            .firstOrNull;
        if (next == null) break;
        if (!await _deliver(sender, next)) break;
      }
    } finally {
      _isDraining = false;
    }
  }

  Future<bool> _deliver(ChatSender sender, Outgoing outgoing) async {
    var chat = outgoing.chat;
    try {
      if (chat.chatId.startsWith(unbornPrefix)) {
        final key = await sender.createChat(
          agentId: chat.agentId,
          requestId: 'request-${outgoing.id}',
        );
        final born = ChatRef(
          machineId: chat.machineId,
          agentId: chat.agentId,
          chatId: key,
        );
        final waiting = of(chat);
        of(born).value = [
          for (final o in waiting.value)
            Outgoing(
              id: o.id,
              chat: born,
              message: o.message,
              mode: o.mode,
              createdAt: o.createdAt,
              state: o.state,
            ),
        ];
        refOf(chat).value = born;
        waiting.value = const [];
        _unborn.value = [born];
        chat = born;
      }
      final files = [
        for (final file in outgoing.message.files)
          await sender.upload(chat, file),
      ];
      await sender.submit(
        chat,
        id: outgoing.id,
        text: outgoing.message.text,
        files: files,
        mode: outgoing.mode,
      );
      events.add('submitted ${outgoing.id}');
      final list = of(chat);
      list.value = [
        for (final o in list.value)
          if (o.id != outgoing.id) o,
      ];
      _unborn.value = [
        for (final ref in _unborn.value)
          if (ref != chat) ref,
      ];
      return true;
    } on Trouble catch (trouble) {
      failures.add(trouble);
      return false;
    }
  }

  @override
  void resend(String id) {}

  @override
  Future<ChatMessage?> takeBack(String id) async {
    for (final list in _lists.values) {
      final found = list.value.where((o) => o.id == id).firstOrNull;
      if (found != null) {
        list.value = [
          for (final o in list.value)
            if (o.id != id) o,
        ];
        return found.message;
      }
    }
    return null;
  }

  @override
  void attach(String machineId, ChatSender sender) {
    events.add('attach');
    this.sender = sender;
    unawaited(drain());
  }

  @override
  void detach(String machineId) {
    events.add('detach');
    sender = null;
  }

  @override
  void forgetMachine(String machineId) {}
}
