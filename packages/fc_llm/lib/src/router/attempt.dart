import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../auth/authorize.dart';
import '../catalog/discovery.dart';
import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../phone/phone_model.dart';
import '../phone/phone_runner.dart';
import '../provider/provider.dart';
import '../transport/anthropic.dart';
import '../transport/bedrock.dart';
import '../transport/gemini.dart';
import '../transport/openai_chat.dart';
import '../transport/openai_responses.dart';
import '../transport/route_call.dart';
import '../transport/timeouts.dart';
import '../transport/transport.dart';
import 'seams.dart';
import 'silence_watch.dart';

final Logger _log = Logger('fc.llm.answer');

LlmTransport transportFor(WireFormat wire) => switch (wire) {
  WireFormat.openAiChat => const OpenAiChatTransport(),
  WireFormat.openAiResponses => const OpenAiResponsesTransport(),
  WireFormat.anthropicMessages => const AnthropicTransport(),
  WireFormat.gemini => const GeminiTransport(),
  WireFormat.bedrock => const BedrockTransport(),
  WireFormat.phone => throw StateError('Nothing is sent to the phone itself.'),
};

/// Sends one request and follows its answer to the end.
final class AttemptRunner {
  AttemptRunner(
    this._http,
    this._clock,
    this._seams, {
    PhoneModel phone = const NoPhoneModel(),
  }) : _phone = PhoneRunner(phone, silenceLimit: _seams.silenceLimit);

  final LlmHttp _http;
  final Clock _clock;
  final RouterSeams _seams;
  final PhoneRunner _phone;

  /// Reports progress through [emit] and returns the finished answer. Throws
  /// an [LlmException]; anything else is a bug.
  Future<LlmCompleted> run(
    RouteCall call,
    void Function(LlmEvent) emit,
    CancelToken cancel,
  ) async {
    if (call.provider.wire == WireFormat.phone) {
      return _phone.run(call, emit, cancel);
    }
    final transport = transportFor(call.provider.wire);
    final asked = _clock.now();
    Duration? silence;
    final request = authorize(await transport.encode(call), call, asked);
    // Not a child of [cancel]: once the answer is complete, the connection
    // may outlive the request to be used again.
    final connection = CancelToken();
    final unlink = cancel.onCancel(connection.cancel);
    final watch = _watch(call, request, connection);
    var isHandedOver = false;
    try {
      final response = await watch.wait(
        _http.send(request, cancel: connection),
      );
      watch.heard();
      if (!response.isSuccess) {
        watch.close();
        throw await _refusal(response, request.secrets, call);
      }
      final events = StreamIterator(
        transport.events(
          WireResponse(
            response.status,
            response.headers,
            response.body.map((bytes) {
              watch.heard();
              return bytes;
            }),
          ),
        ),
      );
      final decoder = transport.decoder(call, (event) {
        silence ??= _clock.now().difference(asked);
        emit(event);
      });
      final completed = await _follow(decoder, events, watch);
      final took = _clock.now().difference(asked);
      _log.info(
        '${call.provider.id}/${call.modelId} began after '
        '${(silence ?? took).inMilliseconds} ms and took '
        '${took.inMilliseconds} ms',
      );
      if (decoder.isFinal) {
        isHandedOver = true;
        _http.drain(events, connection, limit: _seams.drainLimit);
      }
      return completed;
    } finally {
      watch.close();
      unlink();
      if (!isHandedOver) connection.cancel();
    }
  }

  SilenceWatch _watch(
    RouteCall call,
    WireRequest request,
    CancelToken connection,
  ) {
    final provider = call.provider;
    final set = _seams.silenceLimit;
    // About four bytes of a request are a token.
    final tokens = (request.body?.length ?? 0) ~/ 4;
    final limit = set ?? silenceLimit(call.modelId, tokens: tokens);
    final isOwn = provider.isLocal && set == null;
    return SilenceWatch(
      name: provider.name,
      limit: limit,
      first: switch (set) {
        final set? => set,
        _ when isOwn => limit < ownServerLimit ? ownServerLimit : limit,
        _ => firstEventLimit(
          provider,
          limit,
          tokens: tokens,
          effort: call.effort,
        ),
      },
      checkAfter: ownServerCheck,
      check: isOwn ? () => _look(call, connection) : null,
    );
  }

  /// Completes when the server of [call] answers anything at all, and throws
  /// when its computer cannot be reached. One that accepts the connection but is
  /// too busy to answer is there, so that has no limit but the request itself.
  Future<void> _look(RouteCall call, CancelToken connection) async {
    final response = await _http.send(
      authorize(
        WireRequest('GET', modelListUri(call.provider)),
        call,
        _clock.now(),
      ),
      cancel: connection,
    );
    await response.body.listen(null, onError: (_) {}).cancel();
  }

  Future<LlmException> _refusal(
    WireResponse response,
    List<String> secrets,
    RouteCall call,
  ) async {
    final location = response.headers['location'];
    final text = await response.readText();
    if (response.status >= 300 && response.status < 400) {
      final host = location == null ? null : Uri.tryParse(location)?.host;
      return LlmException(
        LlmFailure.formatError,
        'The provider redirected the request${host == null || host.isEmpty ? '' : ' to $host'}. '
        'Keys are not sent along; check the base URL.',
        status: response.status,
      );
    }
    return describeProviderError(
      ProviderError.fromResponse(response.status, response.headers, text),
      now: _clock.now(),
      secrets: secrets,
      isSignIn: call.isSignIn,
      model: call.modelId,
    );
  }

  /// Feeds [decoder] until the answer ends. After the provider has said that
  /// it is complete, nothing that goes wrong can take it back.
  Future<LlmCompleted> _follow(
    StreamDecoder decoder,
    StreamIterator<WireEvent> events,
    SilenceWatch watch,
  ) async {
    // Of a loop that the server has ended, only the count is still missing.
    while (!decoder.isFinal && (decoder.isComplete || !decoder.isLoop)) {
      final next = events.moveNext();
      try {
        final hasNext = decoder.isComplete
            ? await next.timeout(_seams.finishGrace)
            : await watch.wait(next);
        if (!hasNext) break;
        watch.event();
        decoder.add(events.current);
      } on TimeoutException {
        break;
      } on LlmException catch (error) {
        if (error.isCancelled || !decoder.isComplete) rethrow;
        break;
      }
    }
    if (!decoder.isComplete && !decoder.isLoop) {
      throw const LlmException(
        LlmFailure.incompleteResponse,
        'The connection ended in the middle of the answer.',
      );
    }
    return decoder.complete();
  }
}
