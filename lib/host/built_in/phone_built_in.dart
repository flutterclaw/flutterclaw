import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue, Trouble, TroubleKind;
import 'package:fc_core/fc_core.dart' show randomHex;
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_native/fc_native.dart';
import 'package:logging/logging.dart';

import '../../app/services/built_in_ai.dart';

final Logger _log = Logger('host.builtin');

/// The model that is built into the phone, for the agents and for the screens.
final class PhoneBuiltIn implements PhoneModel, BuiltInAi {
  PhoneBuiltIn(this._native, {required this._isAndroid});

  final NativeBuiltIn _native;
  final bool _isAndroid;

  /// Called when [state] is another one.
  void Function() onChanged = () {};

  /// Tells why a download did not work.
  bool Function() isOnline = () => true;

  Future<void>? _reviewing;
  bool _isClosed = false;

  @override
  PhoneModelState? get state => model.value;

  @override
  final LiveValue<PhoneModelState?> model = LiveValue(null);

  @override
  final LiveValue<BuiltInDownload?> download = LiveValue(null);

  /// Several who ask at the same time share one answer.
  @override
  Future<void> review() =>
      _reviewing ??= _review().whenComplete(() => _reviewing = null);

  Future<void> _review() async {
    final BuiltInStatus status;
    try {
      status = await _native.status();
    } on NativeException catch (error) {
      _log.info('The system does not tell about its model: $error');
      return;
    }
    if (_isClosed) return;
    final next = _stateOf(status);
    if (next == state) return;
    model.value = next;
    onChanged();
  }

  PhoneModelState? _stateOf(BuiltInStatus status) {
    final readiness = switch (status.readiness) {
      BuiltInReadiness.none => null,
      BuiltInReadiness.off => PhoneModelReadiness.off,
      BuiltInReadiness.missing => PhoneModelReadiness.missing,
      BuiltInReadiness.loading => PhoneModelReadiness.loading,
      BuiltInReadiness.ready => PhoneModelReadiness.ready,
    };
    if (readiness == null) return null;
    return PhoneModelState(
      id: _isAndroid ? 'gemini-nano' : 'apple-intelligence',
      name: _isAndroid ? 'Gemini Nano' : 'Apple Intelligence',
      readiness: readiness,
      // Not known before it is here. All of them have about this much.
      contextWindow: status.contextWindow > 0 ? status.contextWindow : 4000,
      takesTools: status.takesTools,
    );
  }

  @override
  Stream<PhoneModelEvent> answer(PhoneModelRequest request) async* {
    // It may have become ready since the last look.
    if (phoneModelTrouble(state) != null) await review();
    if (phoneModelTrouble(state) case final trouble?) throw trouble;
    try {
      await for (final event in _native.answer(_requestOf(request))) {
        switch (event) {
          case BuiltInText(:final text):
            yield PhoneModelText(text);
          case BuiltInAnswered():
            yield PhoneModelEnd(
              calls: [
                for (final call in event.calls)
                  PhoneModelCall(
                    id: call.id,
                    name: call.name,
                    argumentsJson: call.argumentsJson,
                  ),
              ],
              isCut: event.isCut,
              inputTokens: event.inputTokens ?? 0,
              outputTokens: event.outputTokens ?? 0,
            );
          case BuiltInFailed() || BuiltInDownloading():
        }
      }
    } on BuiltInException catch (error) {
      if (error.failure == BuiltInFailure.unavailable) {
        await review();
        if (phoneModelTrouble(state) case final trouble?) throw trouble;
      }
      throw _failureOf(error);
    } on NativeException catch (error) {
      throw _exception(LlmFailure.serverError, error.message);
    }
  }

  static BuiltInRequest _requestOf(PhoneModelRequest request) => BuiltInRequest(
    id: randomHex(8),
    system: request.system,
    turns: [
      for (final turn in request.turns)
        BuiltInTurn(
          role: switch (turn.role) {
            LlmRole.user => BuiltInRole.user,
            LlmRole.assistant => BuiltInRole.assistant,
            LlmRole.tool => BuiltInRole.tool,
          },
          text: turn.text,
          calls: [
            for (final call in turn.calls)
              BuiltInCall(
                id: call.id,
                name: call.name,
                argumentsJson: call.argumentsJson,
              ),
          ],
          callId: turn.callId,
          toolName: turn.toolName,
        ),
    ],
    tools: [
      for (final tool in request.tools)
        BuiltInTool(
          name: tool.name,
          purpose: tool.description,
          parametersJson: tool.parametersJson,
        ),
    ],
    temperature: request.temperature,
    maxOutputTokens: request.maxOutputTokens,
  );

  LlmException _failureOf(BuiltInException error) => switch (error.failure) {
    BuiltInFailure.tooLong => _exception(
      LlmFailure.contextOverflow,
      error.message,
    ),
    BuiltInFailure.refused => _exception(
      LlmFailure.contentPolicy,
      error.message,
    ),
    BuiltInFailure.language => _exception(
      LlmFailure.notConfigured,
      error.message,
      code: phoneModelLanguageCode,
    ),
    BuiltInFailure.busy => _exception(
      LlmFailure.overloaded,
      error.message,
      retryAfter: error.retryAfter,
    ),
    BuiltInFailure.quota => _exception(
      LlmFailure.rateLimit,
      error.message,
      retryAfter: error.retryAfter,
    ),
    BuiltInFailure.background => _exception(
      LlmFailure.notConfigured,
      error.message,
      code: phoneModelBackgroundCode,
    ),
    BuiltInFailure.unavailable ||
    BuiltInFailure.failed => _exception(LlmFailure.serverError, error.message),
  };

  LlmException _exception(
    LlmFailure failure,
    String message, {
    String? code,
    Duration? retryAfter,
  }) => LlmException(
    failure,
    message,
    provider: phoneProviderId,
    model: state?.id,
    code: code,
    retryAfter: retryAfter,
  );

  Future<void>? _installing;

  @override
  Future<void> install() =>
      _installing ??= _install().whenComplete(() => _installing = null);

  Future<void> _install() async {
    download.value = const BuiltInDownload(null);
    try {
      await for (final done in _native.download()) {
        if (_isClosed) return;
        download.value = BuiltInDownload(done);
      }
    } on NativeException catch (error) {
      throw Trouble(switch (error.code) {
        NativeErrorCode.unsupported => TroubleKind.unsupported,
        NativeErrorCode.noSpace => TroubleKind.storageFull,
        _ when !isOnline() => TroubleKind.offline,
        _ => TroubleKind.broken,
      }, detail: error.message);
    } finally {
      if (!_isClosed) {
        await review();
        download.value = null;
      }
    }
  }

  void close() {
    _isClosed = true;
    model.close();
    download.close();
  }
}
