import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../error/provider_error.dart';
import '../model/event.dart';
import '../model/usage.dart';
import '../provider/profile.dart';
import 'assistant_draft.dart';
import 'call_tags.dart';
import 'finish_reasons.dart';
import 'openai_chat.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'think_tags.dart';
import 'thoughts.dart';
import 'tool_names.dart';
import 'transport.dart';

/// Decodes a chat-completions stream.
final class OpenAiChatDecoder implements StreamDecoder {
  OpenAiChatDecoder(this._call, void Function(LlmEvent) emit)
    : _draft = AssistantDraft(_call, OpenAiChatTransport.formatName, emit),
      _names = ToolNames(
        _call.request,
        reserved: _call.profile.reservedToolNames,
      );

  final RouteCall _call;
  final AssistantDraft _draft;
  final ToolNames _names;
  final ThinkTagFilter _tags = ThinkTagFilter();

  /// Null when the model was offered no tools: then such a text is no call.
  late final CallTagFilter? _calls = _call.request.tools.isEmpty
      ? null
      : CallTagFilter();
  final Map<int, ToolSlot> _tools = {};
  final StringBuffer _reasoning = StringBuffer();
  final List<JsonMap> _details = [];
  LlmFinish? _finish;
  bool _done = false;
  bool _sawDone = false;
  LlmUsage _usage = const LlmUsage(calls: 1);

  @override
  bool get isComplete => _finish != null || _done;

  @override
  bool get isFinal => _sawDone && isComplete;

  @override
  void add(WireEvent event) {
    if (event.data.trim() == '[DONE]') {
      // Some servers send nothing else to end an answer. An empty answer
      // without a reason is a failure, though.
      _sawDone = true;
      _done =
          !_draft.isEmpty ||
          _calls != null && (_calls.hasDropped || _calls.isInCall);
      return;
    }
    final json = eventJson(event);
    if (json['error'] case final Object error) {
      if (error != '') throw streamError(ProviderError.fromJson(json), _call);
    }
    final id = json.text('id');
    final usage = json.object('usage');
    // The last chunk has usage and no choices, and it follows the finish
    // reason.
    if (usage != null) _usage = _readUsage(usage);
    final choice = json.objects('choices').firstOrNull;
    if (choice == null) return;
    _draft.start(id);
    final delta = choice.object('delta') ?? choice.object('message');
    if (delta != null) _readDelta(delta);
    final reason = choice.text('finish_reason');
    if (reason != null) _finish = _readFinish(reason, choice);
  }

  /// Some servers write the words of other formats, or capitals.
  LlmFinish _readFinish(String reason, JsonMap choice) {
    final word = reason.toLowerCase();
    if (isBrokenOff(word)) {
      throw streamError(
        ProviderError.fromJson(
          choice.object('error') ??
              const {'message': brokenOffMessage, 'type': 'server_error'},
        ),
        _call,
      );
    }
    switch (word) {
      case 'stop' || 'end' || 'eos' || 'end_turn':
        return _finish ?? LlmFinish.stop;
      case 'tool_calls' || 'tool_use' || 'function_call':
        return LlmFinish.toolCalls;
      case 'length' || 'max_tokens' || 'model_length':
        return LlmFinish.length;
      case _ when loopReasons.contains(word):
        return _draft.stopLoop();
      case fullWindowReason:
        return _draft.fillWindow();
      case 'content_filter' || 'sensitive':
        return LlmFinish.contentFilter;
      default:
        reportUnknownReason(word);
        return LlmFinish.stop;
    }
  }

  void _readDelta(JsonMap delta) {
    _readReasoning(delta);
    switch (delta['content']) {
      case final String text:
        _readText(text);
      // Mistral sends typed blocks when a model thinks.
      case final List<Object?> blocks:
        for (final block in blocks.map(asJsonMap).nonNulls) {
          if (block['type'] == 'thinking') {
            for (final part in block.objects('thinking')) {
              _addReasoning(part.str('text') ?? '');
            }
          } else {
            _readText(block.str('text') ?? '');
          }
        }
    }
    if (delta.text('refusal') case final String refusal) {
      _draft.text(refusal);
      _finish = LlmFinish.contentFilter;
    }
    for (final call in delta.objects('tool_calls')) {
      _readToolCall(call);
    }
  }

  void _readText(String text) => _tags.add(text).forEach(_addPiece);

  void _addPiece((bool isThought, String text) piece) {
    final (isThought, text) = piece;
    if (isThought) {
      _addReasoning(text);
    } else {
      _draft.text(_calls?.add(text) ?? text);
    }
  }

  void _addReasoning(String text) {
    _reasoning.write(text);
    _draft.reasoning(text);
  }

  void _readReasoning(JsonMap delta) {
    final plain = delta.str('reasoning_content') ?? delta.str('reasoning');
    final details = delta.objects('reasoning_details');
    details.forEach(_mergeDetail);
    if (plain != null) {
      _addReasoning(plain);
      return;
    }
    for (final detail in details) {
      _addReasoning(detail.str('text') ?? detail.str('summary') ?? '');
    }
  }

  /// Joins the fragments of one reasoning block. Its text must go back whole
  /// and its signature unchanged.
  void _mergeDetail(JsonMap detail) {
    final last = _details.lastOrNull;
    final continues =
        last != null &&
        last['type'] == detail['type'] &&
        last['index'] == detail['index'] &&
        (detail['id'] == null ||
            last['id'] == null ||
            last['id'] == detail['id']);
    if (!continues) {
      _details.add({...detail});
      return;
    }
    for (final MapEntry(:key, :value) in detail.entries) {
      if (value == null) continue;
      final before = last[key];
      final grows = const {'text', 'summary', 'data'}.contains(key);
      last[key] = grows && before is String && value is String
          ? '$before$value'
          : value;
    }
  }

  void _readToolCall(JsonMap call) {
    final function = call.object('function') ?? const {};
    final slot = _slotFor(call, function);
    final id = call.text('id');
    if (id != null) slot.id = id;
    final name = function.text('name');
    if (name != null && slot.name.isEmpty) {
      _draft.announce(slot, name, _names.fromWire(name.trim()));
    }
    switch (function['arguments']) {
      case final String text:
        slot.write(text);
      // Ollama sends the finished object.
      case final Object value:
        slot.arguments.write(jsonEncode(value));
      case null:
        break;
    }
  }

  /// Finds the call a fragment belongs to. Several servers leave out the index
  /// or use zero for every parallel call. A new call then begins with a name,
  /// and with a new id or, where ids are missing too, after arguments that
  /// were already whole.
  ToolSlot _slotFor(JsonMap call, JsonMap function) {
    final index = call.integer('index') ?? 0;
    final current = _tools[index];
    if (current != null) {
      final id = call.text('id');
      final isNew =
          function.text('name') != null &&
          (id != null
              ? current.id.isNotEmpty && id != current.id
              : (function['arguments'] ?? '') != '' &&
                    tryDecodeJsonObject('${current.arguments}') != null);
      if (!isNew) return current;
    }
    return _tools[index] = _draft.add(ToolSlot());
  }

  LlmUsage _readUsage(JsonMap usage) {
    final prompt = splitPrompt(
      usage.integer('prompt_tokens') ?? 0,
      usage.object('prompt_tokens_details') ?? const {},
      cached:
          usage.integer('prompt_cache_hit_tokens') ??
          usage.integer('cached_tokens'),
    );
    return LlmUsage(
      input: prompt.input,
      output: usage.integer('completion_tokens') ?? 0,
      cacheRead: prompt.cacheRead,
      cacheWrite: prompt.cacheWrite,
      reasoning:
          usage
              .object('completion_tokens_details')
              ?.integer('reasoning_tokens') ??
          0,
      calls: 1,
    );
  }

  @override
  bool get isLoop => _draft.isLoop;

  @override
  LlmCompleted complete() {
    _tags.finish().forEach(_addPiece);
    _draft.text(_calls?.finish() ?? '');
    final state = _replay();
    if (state != null) _draft.slots.insert(0, StateSlot(state));
    return _draft.complete(
      _finish ?? LlmFinish.stop,
      _usage,
      lostCall: _calls?.hasDropped ?? false,
    );
  }

  /// What the provider may want back with the next request.
  JsonMap? _replay() => switch (replayStyleOf(_call)) {
    ReasoningReplay.none => null,
    ReasoningReplay.details when _details.isNotEmpty => {
      'reasoning_details': _details,
    },
    _ when _reasoning.isEmpty => null,
    ReasoningReplay.details => {'reasoning': '$_reasoning'},
    _ => {'reasoning_content': '$_reasoning'},
  };
}
