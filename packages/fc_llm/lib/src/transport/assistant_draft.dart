import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../model/request.dart';
import '../model/usage.dart';
import 'finish_reasons.dart';
import 'repetition.dart';
import 'route_call.dart';

/// A piece of the answer in the order the provider sent it.
sealed class DraftSlot {
  /// Provider data attached to this piece, such as a signature. Kept for the
  /// replay state.
  JsonMap attributes = {};
}

final class TextSlot extends DraftSlot {
  final StringBuffer buffer = StringBuffer();
}

final class ToolSlot extends DraftSlot {
  String id = '';
  String name = '';
  final StringBuffer arguments = StringBuffer();
  final BlankWatch _blanks = BlankWatch();
  bool announced = false;

  /// Adds a piece of the arguments as it arrives.
  void write(String delta) {
    arguments.write(delta);
    if (!_blanks.add(delta)) return;
    throw const LlmException(
      LlmFailure.incompleteResponse,
      'The provider sent blanks without end in place of a tool call.',
    );
  }
}

/// Provider state that is not content: a thinking block, a reasoning item.
final class StateSlot extends DraftSlot {
  StateSlot(this.json);

  final JsonMap json;
}

/// Collects a streamed answer and reports it as it grows.
///
/// All decoders share it, so tool call ids, finish reasons and replay state
/// follow the same rules on every wire.
final class AssistantDraft {
  AssistantDraft(this._call, this._format, this._emit);

  final RouteCall _call;
  final String _format;
  final void Function(LlmEvent) _emit;
  final List<DraftSlot> slots = [];
  final StringBuffer _reasoning = StringBuffer();
  final LoopWatch _textWatch = LoopWatch();
  final LoopWatch _reasoningWatch = LoopWatch();
  bool _isLoop = false;
  bool _started = false;
  bool _fillsWindow = false;
  int _toolCount = 0;

  ModelRef get _model => _call.model.ref;

  bool get isEmpty => slots.isEmpty;

  bool get hasText => _text.trim().isNotEmpty;

  /// Whether the model only repeats itself, so that nothing it still sends is
  /// worth waiting and paying for.
  bool get isLoop => _isLoop;

  /// The server found a loop itself and ended the answer.
  LlmFinish stopLoop() {
    _isLoop = true;
    return LlmFinish.length;
  }

  /// The answer ends because the window is full, which cuts it like any other
  /// limit. With nothing to show for it, only a shorter conversation helps.
  LlmFinish fillWindow() {
    if (!hasText) {
      throw const LlmException(
        LlmFailure.contextOverflow,
        'The conversation no longer fits into the context window of the model.',
        code: fullWindowReason,
      );
    }
    _fillsWindow = true;
    return LlmFinish.length;
  }

  /// Reports the start of the answer; later calls do nothing.
  void start([String? responseId]) {
    if (_started) return;
    _started = true;
    _emit(LlmStarted(_model, responseId: responseId));
  }

  T add<T extends DraftSlot>(T slot) {
    slots.add(slot);
    return slot;
  }

  /// The text piece being written; a new one if something else came last.
  TextSlot get openText => switch (slots.lastOrNull) {
    final TextSlot slot => slot,
    _ => add(TextSlot()),
  };

  void text(String delta, {TextSlot? to}) {
    if (delta.isEmpty) return;
    start();
    (to ?? openText).buffer.write(delta);
    _emit(TextDelta(delta));
    if (!_isLoop && _textWatch.add(delta)) _isLoop = true;
  }

  void reasoning(String delta) {
    if (delta.isEmpty) return;
    start();
    _reasoning.write(delta);
    _emit(ReasoningDelta(delta));
    if (!_isLoop && _reasoningWatch.add(delta)) _isLoop = true;
  }

  /// Separates two reasoning summaries.
  void reasoningBreak() {
    if (_reasoning.isNotEmpty) reasoning('\n\n');
  }

  /// Reports a tool call as soon as its name is known.
  void announce(ToolSlot slot, String wireName, String name) {
    slot.name = name;
    if (slot.announced || wireName.isEmpty) return;
    slot.announced = true;
    start();
    _emit(ToolCallStarted(_toolCount++, name));
  }

  /// [lostCall] when the model wanted to call a tool and did it in a way that
  /// cannot be used. The answer then says so, although it has no call.
  /// [isUnfinished] when the provider said that the answer itself is missing.
  LlmCompleted complete(
    LlmFinish finish,
    LlmUsage usage, {
    bool lostCall = false,
    bool isUnfinished = false,
  }) {
    start();
    // Providers count at the end, which an answer that was left never reaches.
    // What came is paid for all the same.
    if (_isLoop && finish == LlmFinish.stop) usage = _atLeastShown(usage);
    if (finish != LlmFinish.contentFilter &&
        !slots.any((slot) => slot is ToolSlot) &&
        endsInLoop(_text, isCut: finish == LlmFinish.length)) {
      _isLoop = true;
    }
    if (_isLoop) finish = LlmFinish.length;
    final cutCalls = <String>[];
    if (finish == LlmFinish.length) {
      // The limit cut a call in half: it can neither run nor stay in history.
      // Of a model that is stuck, no call runs.
      slots.removeWhere((slot) {
        if (slot is! ToolSlot ||
            !_isLoop && tryDecodeJsonObject('${slot.arguments}') != null) {
          return false;
        }
        if (slot.name.isNotEmpty) cutCalls.add(slot.name);
        return true;
      });
    }
    final parts = <ContentPart>[];
    final items = <JsonMap>[];
    final ids = _UniqueIds(_call.request.messages);
    for (final slot in slots) {
      switch (slot) {
        case TextSlot(:final buffer):
          if (buffer.isEmpty && slot.attributes.isEmpty) continue;
          items.add({'part': parts.length, ...slot.attributes});
          parts.add(TextPart('$buffer'));
        case ToolSlot(:final name, :final arguments):
          if (name.isEmpty) continue;
          items.add({'part': parts.length, ...slot.attributes});
          parts.add(
            ToolCallPart(
              id: ids.claim(slot.id),
              name: name,
              argumentsJson: arguments.isEmpty ? '{}' : '$arguments',
            ),
          );
        case StateSlot(:final json):
          items.add({'state': json});
      }
    }
    final hasState = items.any(
      (item) => item.length > 1 || item.containsKey('state'),
    );
    final calls = parts.any((part) => part is ToolCallPart);
    return LlmCompleted(
      message: LlmMessage(
        LlmRole.assistant,
        List.unmodifiable(parts),
        replay: hasState
            ? ReplayState(
                format: _format,
                host: _call.provider.host,
                model: _model.model,
                items: List.unmodifiable(items),
              )
            : null,
      ),
      finish: switch (finish) {
        LlmFinish.stop when calls || lostCall => LlmFinish.toolCalls,
        LlmFinish.toolCalls when !calls && !lostCall => LlmFinish.stop,
        _ => finish,
      },
      usage: usage,
      model: _model,
      reasoning: '$_reasoning',
      fillsWindow: _fillsWindow,
      cutCalls: List.unmodifiable(cutCalls),
      isLoop: _isLoop,
      isUnfinished: isUnfinished && finish == LlmFinish.stop && !calls,
    );
  }

  String get _text => [
    for (final slot in slots)
      if (slot is TextSlot) '${slot.buffer}',
  ].join();

  LlmUsage _atLeastShown(LlmUsage usage) {
    final shown = (_text.length + _reasoning.length) ~/ 4;
    return shown <= usage.output
        ? usage
        : LlmUsage(
            input: usage.input,
            output: shown,
            cacheRead: usage.cacheRead,
            cacheWrite: usage.cacheWrite,
            reasoning: usage.reasoning,
            calls: usage.calls,
          );
  }
}

/// Tool results are matched to calls by id, so an id must be unique in the
/// whole conversation. Some servers count from zero in every answer.
final class _UniqueIds {
  _UniqueIds(List<LlmMessage> history) {
    for (final message in history) {
      for (final call in message.toolCalls) {
        _used.add(call.id);
      }
    }
  }

  final Set<String> _used = {};

  String claim(String wanted) {
    var id = wanted.trim();
    if (id.isEmpty || !_used.add(id)) {
      do {
        id = 'call_${randomHex(12)}';
      } while (!_used.add(id));
    }
    return id;
  }
}

/// A step of an assistant message on its way back to its provider.
sealed class ReplayStep {
  const ReplayStep();
}

/// Content, with the provider data that belonged to it.
final class PartStep extends ReplayStep {
  const PartStep(this.part, [this.attributes = const {}]);

  final ContentPart part;
  final JsonMap attributes;
}

final class StateStep extends ReplayStep {
  const StateStep(this.json);

  final JsonMap json;
}

/// Puts [message] back in the order the provider produced it. Without usable
/// state that is just its parts.
List<ReplayStep> replaySteps(LlmMessage message, ReplayState? state) {
  if (state == null) {
    return [for (final part in message.parts) PartStep(part)];
  }
  final steps = <ReplayStep>[];
  final seen = <int>{};
  for (final item in state.items) {
    final json = item.object('state');
    if (json != null) {
      steps.add(StateStep(json));
      continue;
    }
    final index = item.integer('part');
    if (index == null || index < 0 || index >= message.parts.length) continue;
    seen.add(index);
    steps.add(PartStep(message.parts[index], item));
  }
  for (var i = 0; i < message.parts.length; i++) {
    if (!seen.contains(i)) steps.add(PartStep(message.parts[i]));
  }
  return steps;
}

/// The arguments of [call] as an object. Text that is not one is replaced: a
/// provider that parses history would refuse the whole conversation for it.
JsonMap toolArguments(ToolCallPart call) =>
    tryDecodeJsonObject(call.argumentsJson) ?? const {};

/// Like [toolArguments], keeping the exact text whenever it is valid.
String toolArgumentsText(ToolCallPart call) =>
    tryDecodeJsonObject(call.argumentsJson) == null
    ? jsonEncode(const <String, Object?>{})
    : call.argumentsJson;
