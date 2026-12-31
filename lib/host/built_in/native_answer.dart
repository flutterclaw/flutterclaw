import 'package:fc_core/fc_core.dart' show randomHex;
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_native/fc_native.dart';

/// Has a model of the phone answer [request]: [openModel], or the one of the
/// system. [trouble] tells why it cannot when it says that it is not there, and
/// [onSpeed] hears how fast an open one was.
Stream<PhoneModelEvent> answerOf(
  NativeBuiltIn native,
  PhoneModelRequest request, {
  required Future<LlmException?> Function() trouble,
  OpenModel? openModel,
  void Function(OpenModelSpeed speed)? onSpeed,
}) async* {
  final model = request.model;
  try {
    await for (final event in native.answer(_requestOf(request, openModel))) {
      switch (event) {
        case BuiltInText(:final text):
          yield PhoneModelText(text);
        case BuiltInAnswered():
          if (event.speed case final speed?) onSpeed?.call(speed);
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
      if (await trouble() case final trouble?) throw trouble;
    }
    throw _failureOf(error, model);
  } on NativeException catch (error) {
    throw _exception(model, LlmFailure.serverError, error.message);
  }
}

BuiltInRequest _requestOf(PhoneModelRequest request, OpenModel? openModel) =>
    BuiltInRequest(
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
            images: turn.images,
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
      openModel: openModel,
    );

LlmException _failureOf(BuiltInException error, ModelRef model) =>
    switch (error.failure) {
      BuiltInFailure.tooLong => _exception(
        model,
        LlmFailure.contextOverflow,
        error.message,
      ),
      BuiltInFailure.refused => _exception(
        model,
        LlmFailure.contentPolicy,
        error.message,
      ),
      BuiltInFailure.language => _exception(
        model,
        LlmFailure.notConfigured,
        error.message,
        code: phoneModelLanguageCode,
      ),
      BuiltInFailure.busy => _exception(
        model,
        LlmFailure.overloaded,
        error.message,
        retryAfter: error.retryAfter,
      ),
      BuiltInFailure.quota => _exception(
        model,
        LlmFailure.rateLimit,
        error.message,
        retryAfter: error.retryAfter,
      ),
      BuiltInFailure.background => _exception(
        model,
        LlmFailure.notConfigured,
        error.message,
        code: phoneModelBackgroundCode,
      ),
      BuiltInFailure.unavailable || BuiltInFailure.failed => _exception(
        model,
        LlmFailure.serverError,
        error.message,
      ),
    };

LlmException _exception(
  ModelRef model,
  LlmFailure failure,
  String message, {
  String? code,
  Duration? retryAfter,
}) => LlmException(
  failure,
  message,
  provider: model.provider,
  model: model.model,
  code: code,
  retryAfter: retryAfter,
);
