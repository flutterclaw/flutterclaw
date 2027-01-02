import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../model/usage.dart';
import '../transport/repetition.dart';
import '../transport/route_call.dart';
import 'phone_model.dart';

/// Asks a model of the phone, which is reached without a connection.
final class PhoneRunner {
  const PhoneRunner(this._phone, {this.silenceLimit});

  final PhoneModel _phone;
  final Duration? silenceLimit;

  /// It reads the whole request again before each answer, and a warm phone is
  /// slow at it.
  static const Duration _silence = Duration(seconds: 120);

  /// Like `AttemptRunner.run`.
  Future<LlmCompleted> run(
    RouteCall call,
    void Function(LlmEvent) emit,
    CancelToken cancel,
  ) async {
    final limit = silenceLimit ?? _silence;
    final events = StreamIterator(_phone.answer(phoneRequestOf(call)));
    final text = StringBuffer();
    final watch = LoopWatch();
    var hasStarted = false;
    try {
      while (await cancel.race(events.moveNext().timeout(limit))) {
        final event = events.current;
        if (!hasStarted) emit(LlmStarted(call.model.ref));
        hasStarted = true;
        switch (event) {
          case PhoneModelText(text: final piece):
            if (piece.isEmpty) continue;
            text.write(piece);
            emit(TextDelta(piece));
            // It would go on until the battery is empty.
            if (watch.add(piece)) {
              return _completed(
                PhoneModelEnd(outputTokens: text.length ~/ 4, isCut: true),
                '$text',
                call,
                emit,
              );
            }
          case PhoneModelEnd():
            return _completed(event, '$text', call, emit);
        }
      }
    } on TimeoutException {
      throw LlmException(
        LlmFailure.timeout,
        'The model of the phone said nothing for ${limit.inSeconds} s.',
      );
    } finally {
      // The phone may take a moment to stop, and nobody has to wait for it.
      unawaited(events.cancel());
    }
    throw const LlmException(
      LlmFailure.incompleteResponse,
      'The model of the phone stopped in the middle of the answer.',
    );
  }

  static LlmCompleted _completed(
    PhoneModelEnd end,
    String text,
    RouteCall call,
    void Function(LlmEvent) emit,
  ) {
    for (final (index, call) in end.calls.indexed) {
      emit(ToolCallStarted(index, call.name));
    }
    return LlmCompleted(
      message: LlmMessage(LlmRole.assistant, [
        if (text.isNotEmpty) TextPart(text),
        for (final call in end.calls)
          ToolCallPart(
            id: call.id.isEmpty ? 'call-${randomHex(6)}' : call.id,
            name: call.name,
            argumentsJson: call.argumentsJson,
          ),
      ]),
      isLoop: end.calls.isEmpty && endsInLoop(text, isCut: end.isCut),
      finish: end.isCut
          ? LlmFinish.length
          : end.calls.isEmpty
          ? LlmFinish.stop
          : LlmFinish.toolCalls,
      usage: LlmUsage(
        input: end.inputTokens,
        output: end.outputTokens,
        calls: 1,
      ),
      model: call.model.ref,
    );
  }
}

/// What the phone is asked for [call].
PhoneModelRequest phoneRequestOf(RouteCall call) {
  final request = call.request;
  return PhoneModelRequest(
    model: call.model.ref,
    system: request.system.full,
    turns: _turnsOf(
      request.messages,
      seen: call.model.supportsImages
          ? _latestPictures(request.messages)
          : const {},
    ),
    tools: [
      for (final tool in request.tools)
        PhoneModelTool(
          name: tool.name,
          description: tool.description,
          parametersJson: jsonEncode(tool.parameters),
        ),
    ],
    temperature: request.temperature,
    maxOutputTokens: request.maxOutputTokens,
  );
}

/// How many pictures of a chat the model looks at. It reads them again before
/// each answer, and each takes a part of its small window.
const int _maxPictures = 2;

/// The newest pictures the user sent.
Set<MediaPart> _latestPictures(List<LlmMessage> messages) => Set.identity()
  ..addAll(
    [
          for (final message in messages)
            if (message.role == LlmRole.user)
              for (final part in message.parts.whereType<MediaPart>())
                if (PhoneModelState.pictureTypes.contains(part.mimeType)) part,
        ].reversed
        // A file that was deleted would fail the whole answer.
        .where((part) => File(part.blob.path).existsSync())
        .take(_maxPictures),
  );

List<PhoneModelTurn> _turnsOf(
  List<LlmMessage> messages, {
  required Set<MediaPart> seen,
}) {
  final turns = <PhoneModelTurn>[];
  for (final message in messages) {
    switch (message.role) {
      case LlmRole.user:
        final images = [
          for (final part in message.parts.whereType<MediaPart>())
            if (seen.contains(part)) part.blob.path,
        ];
        final text = _textOf([
          for (final part in message.parts)
            if (!seen.contains(part)) part,
        ]);
        // The models of phones expect the two sides to take turns.
        if (turns.lastOrNull case PhoneModelTurn(
          role: LlmRole.user,
          text: final before,
          images: final earlier,
        )) {
          turns.last = PhoneModelTurn(
            LlmRole.user,
            [before, text].where((part) => part.isNotEmpty).join('\n\n'),
            images: [...earlier, ...images],
          );
        } else {
          turns.add(PhoneModelTurn(LlmRole.user, text, images: images));
        }
      case LlmRole.assistant:
        final calls = [
          for (final call in message.toolCalls)
            PhoneModelCall(
              id: call.id,
              name: call.name,
              argumentsJson: call.argumentsJson.trim().isEmpty
                  ? '{}'
                  : call.argumentsJson,
            ),
        ];
        if (message.text.isEmpty && calls.isEmpty) continue;
        turns.add(
          PhoneModelTurn(LlmRole.assistant, message.text, calls: calls),
        );
      case LlmRole.tool:
        for (final result in message.parts.whereType<ToolResultPart>()) {
          turns.add(
            PhoneModelTurn(
              LlmRole.tool,
              _textOf(result.parts),
              callId: result.callId,
              toolName: result.toolName,
            ),
          );
        }
    }
  }
  return turns;
}

String _textOf(List<ContentPart> parts) => [
  for (final part in parts)
    if (part is TextPart)
      part.text
    else if (part is MediaPart)
      '[A file you cannot open: ${part.name ?? part.mimeType}]',
].join('\n');
