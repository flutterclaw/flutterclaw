import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import '../api/trouble.dart';
import '../ports/outbox.dart';
import 'chat/chat_settings.dart';
import 'chat/gateway_files.dart';
import 'chat/side_questions.dart';
import 'openclaw_core.dart';
import 'openclaw_errors.dart';
import 'openclaw_session_keys.dart';

final _log = Logger('client.openclaw.send');

/// Base64 of more than this is computed away from the screen.
const _isolateFrom = 32 * 1024;

/// Hands the messages of the outbox to a gateway.
///
/// The id of a message is its idempotency key, so the gateway takes it once
/// however often it is offered.
final class OpenClawSender implements ChatSender {
  OpenClawSender(
    this._core,
    this._settings,
    this._sides, {
    required this.isRunning,
  });

  final OpenClawCore _core;
  final ChatSettings _settings;
  final SideQuestions _sides;

  /// Whether an answer is being written in the chat.
  final bool Function(String sessionKey) isRunning;

  /// Messages that were offered before and may have arrived.
  final Set<String> _offered = {};

  /// Whether the gateway understands how a message is queued.
  bool _sendsQueueMode = true;

  int _busy = 0;

  /// Whether something is being handed over.
  bool get isBusy => _busy > 0;

  @override
  Future<String> createChat({
    required String agentId,
    required String requestId,
    CancelToken? cancel,
  }) => _run(() async {
    final key = SessionKey.forNewChat(agentId, requestId);
    final gateway = _core.reachable;
    final answer = await gateway.connection.request(
      'sessions.create',
      params: {'key': key, 'agentId': agentId, 'idempotencyKey': requestId},
      cancel: cancel,
      isIdempotent: true,
    );
    return answer.text('key') ?? key;
  });

  @override
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) => _run(() async {
    final policy = _core.connection?.hello?.policy;
    final isImage = file.mimeType.startsWith('image/');
    final limit =
        (isImage ? policy?.maxImageBytes : null) ??
        policy?.maxAttachmentBytes ??
        // What fits in one frame once it is encoded.
        ((policy?.maxPayload ?? 26214400) * 3 ~/ 4 - 64 * 1024);
    Trouble tooLarge() => Trouble(
      TroubleKind.tooLarge,
      detail: '${file.name} is larger than ${limit ~/ 1024} KB',
    );
    if ((file.size ?? 0) > limit) throw tooLarge();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.open()) {
      cancel?.throwIfCancelled();
      bytes.add(chunk);
      if (bytes.length > limit) throw tooLarge();
      if (file.size case final size? when size > 0) {
        onProgress?.call((bytes.length / size).clamp(0, 1).toDouble());
      }
    }
    final data = bytes.takeBytes();
    final content = data.length > _isolateFrom
        ? await _encodeAway(data)
        : base64Encode(data);
    onProgress?.call(1);
    return {
      'name': file.name,
      'mimeType': file.mimeType.isEmpty
          ? GatewayMedia.mimeTypeOf(file.name, null)
          : file.mimeType,
      'content': content,
    };
  });

  static Future<String> _encodeAway(Uint8List bytes) =>
      Isolate.run(() => base64Encode(bytes));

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
  }) => _run(() async {
    final gateway = _core.reachable;
    final key = chat.chatId;
    await _applySettings(chat, gateway);
    // An attempt whose answer got lost may have arrived; a gateway forgets
    // ids after a while, its transcript does not.
    if (!_offered.add(id) && await _hasArrived(gateway, key, id, cancel)) {
      return;
    }
    final params = <String, Object?>{
      'sessionKey': key,
      'message': text,
      'idempotencyKey': id,
      if (files.isNotEmpty)
        'attachments': [
          for (final file in files)
            ChatAttachment(
              base64: file.str('content') ?? '',
              mimeType: file.str('mimeType') ?? 'application/octet-stream',
              fileName: file.str('name'),
            ).toJson(),
        ],
    };
    final question = SideQuestions.questionIn(text);
    final queueMode = !_sendsQueueMode || !isRunning(key) || question != null
        ? null
        : mode == SendMode.afterThis
        ? 'followup'
        : 'steer';
    try {
      await _send(gateway, {...params, 'queueMode': ?queueMode}, cancel);
    } on GatewayRejected catch (error) {
      if (queueMode == null || !error.error.message.contains('queueMode')) {
        rethrow;
      }
      _sendsQueueMode = false;
      await _send(gateway, params, cancel);
    }
    _offered.remove(id);
    if (question != null && question.isNotEmpty) {
      _sides.sent(key, question, runId: id);
    }
  });

  Future<void> _send(
    OpenClawOperator gateway,
    JsonMap params,
    CancelToken? cancel,
  ) => gateway.connection.request(
    'chat.send',
    params: params,
    cancel: cancel,
    isIdempotent: true,
    timeout: const Duration(seconds: 60),
  );

  Future<bool> _hasArrived(
    OpenClawOperator gateway,
    String key,
    String id,
    CancelToken? cancel,
  ) async {
    final history = ChatHistory.fromJson(
      await gateway.connection.request(
        'chat.history',
        params: {'sessionKey': key, 'limit': 20},
        cancel: cancel,
        isIdempotent: true,
      ),
    );
    return history.inFlight?.runId == id ||
        history.messages.any((m) => m.isSentWith(id));
  }

  /// What was chosen for a chat before it existed is set before its first
  /// message.
  Future<void> _applySettings(ChatRef chat, OpenClawOperator gateway) async {
    for (final temporary in _settings.chats.toList()) {
      final ref = ChatRef(
        machineId: chat.machineId,
        agentId: chat.agentId,
        chatId: temporary,
      );
      if (_core.context.outbox.refOf(ref).value != chat) continue;
      final chosen = _settings.of(temporary)!;
      try {
        await gateway.sessions.patch(
          chat.chatId,
          SessionPatch(
            model: chosen.model == null ? const Keep() : SetTo(chosen.model),
            thinkingLevel: chosen.effort == null
                ? const Keep()
                : SetTo(chosen.effort),
          ),
        );
      } on GatewayRejected catch (error) {
        // The message matters more than the choice.
        _log.warning('Applying a setting failed: ${error.error.code}');
      }
      _settings.forget(temporary);
    }
  }

  Future<T> _run<T>(Future<T> Function() call) async {
    _busy++;
    try {
      return await call();
    } on CancelledException {
      rethrow;
    } on Exception catch (error) {
      throw openClawTrouble(error);
    } finally {
      _busy--;
      if (_busy == 0) _core.context.busyChanged();
    }
  }
}
