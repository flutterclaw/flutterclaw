import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../auth/authorize.dart';
import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../http/transport_failure.dart';
import '../model/error.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../router/router_core.dart';
import '../transport/route_call.dart';
import 'live_protocol.dart';

/// One connection of a call, open and set up.
final class LiveLine {
  LiveLine._(this._socket, this._secrets, this._now);

  /// Connects with [credential], sends [setup] and waits until the model
  /// listens. The key travels in a header: Google also takes it in the address,
  /// and addresses end up in logs. Throws an [LlmException].
  static Future<LiveLine> open({
    required RouterCore core,
    required ProviderConfig provider,
    required ModelRef model,
    required Credential? credential,
    required JsonMap setup,
    required CancelToken cancel,
    required void Function(LiveLine line, LiveMessage message) onMessage,
    required void Function(LiveLine line, LlmException why) onLost,
  }) async {
    final address = liveAddress(provider.baseUrl);
    final request = authorize(
      WireRequest('GET', address),
      RouteCall(
        request: LlmRequest(
          models: [model],
          system: SystemPrompt.none,
          messages: const [],
          cancel: cancel,
        ),
        provider: provider,
        profile: profileOf(provider),
        model: core.registry.info(model),
        credential: credential,
        clock: core.clock,
      ),
      core.clock.now(),
    );
    LiveLine? line;
    try {
      final connecting = IoMessageSocket.connect(
        address,
        headers: request.headers,
        timeout: _patience,
        keepAlive: _keepAlive,
      );
      final MessageSocket socket;
      try {
        socket = await cancel.race(connecting);
      } on CancelledException {
        // It may still open, and then nobody else would close it.
        connecting.then((late) => late.close()).ignore();
        rethrow;
      }
      line = LiveLine._(socket, request.secrets, core.clock.now);
      line._listen(onMessage, onLost);
      socket.send(jsonEncode(setup));
      await cancel.race(line._ready.future.timeout(_patience));
      return line;
    } on Object catch (error) {
      line?.close();
      throw _describe(error, address.host, request.secrets, core.clock.now());
    }
  }

  static LlmException _describe(
    Object error,
    String host,
    List<String> secrets,
    DateTime now,
  ) => switch (error) {
    CancelledException(:final reason) => LlmException(
      LlmFailure.cancelled,
      reason ?? 'Cancelled.',
    ),
    SocketRefused(:final status, :final body) => describeProviderError(
      ProviderError.fromResponse(status, const {}, body),
      now: now,
      secrets: secrets,
    ),
    _ => transportFailure(error, host: host, secrets: secrets),
  };

  static const Duration _patience = Duration(seconds: 15);

  /// Somebody waits for an answer, so a dead connection is noticed soon.
  static const KeepAlive _keepAlive = KeepAlive(
    idle: Duration(seconds: 5),
    interval: Duration(seconds: 3),
  );

  final MessageSocket _socket;
  final List<String> _secrets;
  final DateTime Function() _now;
  final Completer<void> _ready = Completer();
  bool _isLeft = false;

  bool get isOpen => !_isLeft;

  void _listen(
    void Function(LiveLine line, LiveMessage message) onMessage,
    void Function(LiveLine line, LlmException why) onLost,
  ) {
    _socket.messages.listen((text) {
      final json = tryDecodeJsonObject(text);
      if (json == null || _isLeft) return;
      final message = LiveMessage(json);
      if (message.isReady && !_ready.isCompleted) _ready.complete();
      onMessage(this, message);
    });
    unawaited(
      _socket.done.then((close) {
        if (_isLeft) return;
        _isLeft = true;
        final why = describeClose(close, now: _now(), secrets: _secrets);
        if (_ready.isCompleted) {
          onLost(this, why);
        } else {
          _ready.completeError(why);
        }
      }),
    );
  }

  void send(JsonMap message) => _socket.send(jsonEncode(message));

  /// Leaves without a word to whoever listens.
  void close() {
    _isLeft = true;
    unawaited(_socket.close());
  }
}

/// Why a server ended a call. It says so in a few words behind a code that
/// tells little.
LlmException describeClose(
  SocketClose close, {
  required DateTime now,
  Iterable<String> secrets = const [],
}) {
  final text = close.reason.toLowerCase();
  final status = switch (close.code) {
    _ when text.contains('models/') && text.contains('not ') => 404,
    _ when text.contains('quota') => 429,
    _ when text.contains('permission denied') => 403,
    1002 || 1003 || 1007 => 400,
    1011 => 500,
    _ => null,
  };
  if (status == null && text.isEmpty) {
    return const LlmException(
      LlmFailure.network,
      'The connection of the call was lost.',
    );
  }
  return describeProviderError(
    ProviderError(message: close.reason, status: status),
    now: now,
    secrets: secrets,
  );
}
