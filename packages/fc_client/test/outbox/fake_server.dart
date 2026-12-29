import 'dart:async';

import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';

import '../support/api.dart';

/// What a [ChatSender] is asked to do.
enum Call { create, upload, submit }

/// A machine that keeps its promise: the same id has an effect only once.
final class FakeServer {
  /// Request id to chat id.
  final Map<String, String> chats = {};

  /// Per chat, in the order of arrival.
  final Map<String, List<({String id, String text, List<JsonMap> files})>>
  received = {};

  /// Names of files that were uploaded completely, also repeated ones.
  final List<String> uploads = [];

  /// How often each call was made.
  final Map<Call, int> calls = {for (final call in Call.values) call: 0};

  /// Handed out while a call is on its way there, and on its way back. Return
  /// normally to let it pass.
  FutureOr<void> Function(Call call) onWay = (_) {};
  FutureOr<void> Function(Call call) onReturn = (_) {};

  /// What the user has to agree to before a message is taken.
  String? question;

  List<String> texts(String chatId) => [
    for (final message in received[chatId] ?? const <Never>[]) message.text,
  ];

  int _generation = 0;

  ChatSender connect() => _Sender(this, _generation);

  /// Whoever is connected is dead from now on: what they asked for has no
  /// effect any more, and they hear nothing.
  void cut() => _generation++;
}

final class _Sender implements ChatSender {
  _Sender(this._server, this._generation);

  final FakeServer _server;
  final int _generation;

  Future<void> _orDie() => _generation == _server._generation
      ? Future.value()
      : Completer<void>().future;

  Future<T> _call<T>(Call call, FutureOr<T> Function() effect) async {
    await _orDie();
    _server.calls[call] = _server.calls[call]! + 1;
    await _server.onWay(call);
    await _orDie();
    final result = await effect();
    await _server.onReturn(call);
    await _orDie();
    return result;
  }

  @override
  Future<String> createChat({
    required String agentId,
    required String requestId,
    CancelToken? cancel,
  }) => _call(
    Call.create,
    () => _server.chats.putIfAbsent(
      requestId,
      () => 'chat${_server.chats.length + 1}',
    ),
  );

  @override
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) => _call(Call.upload, () async {
    var size = 0;
    await for (final piece in file.open()) {
      size += piece.length;
      onProgress?.call(size / file.size!);
    }
    _server.uploads.add(file.name);
    return {'name': file.name, 'size': size};
  });

  @override
  Future<void> submit(
    ChatRef chat, {
    required String id,
    required String text,
    required List<JsonMap> files,
    required SendMode mode,
    bool isShared = false,
    String? agreedTo,
    CancelToken? cancel,
  }) => _call(Call.submit, () {
    final question = _server.question;
    if (question != null) {
      if (question != agreedTo) {
        throw Trouble(TroubleKind.refusedByMachine, question: question);
      }
      _server.question = null;
    }
    final messages = _server.received.putIfAbsent(chat.chatId, () => []);
    if (messages.any((message) => message.id == id)) return;
    messages.add((id: id, text: text, files: files));
  });
}
