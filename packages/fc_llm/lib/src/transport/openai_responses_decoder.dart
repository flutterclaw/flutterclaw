import 'package:fc_core/fc_core.dart';

import '../error/provider_error.dart';
import '../model/event.dart';
import '../model/usage.dart';
import 'assistant_draft.dart';
import 'openai_chat.dart';
import 'openai_responses.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'tool_names.dart';
import 'transport.dart';

/// Decodes a Responses stream.
///
/// Deltas are shown as they come; the message itself is built from the
/// finished items, which are what the provider wants back.
final class OpenAiResponsesDecoder implements StreamDecoder {
  OpenAiResponsesDecoder(this._call, void Function(LlmEvent) emit)
    : _draft = AssistantDraft(_call, OpenAiResponsesTransport.formatName, emit),
      _names = ToolNames(
        _call.request,
        reserved: _call.profile.reservedToolNames,
      );

  final RouteCall _call;
  final AssistantDraft _draft;
  final ToolNames _names;
  final Map<int, DraftSlot> _items = {};
  final Set<int> _finished = {};
  bool _refused = false;
  LlmFinish? _finish;
  LlmUsage _usage = const LlmUsage(calls: 1);

  @override
  bool get isComplete => _finish != null;

  @override
  bool get isFinal => isComplete;

  @override
  void add(WireEvent event) {
    if (event.data.trim() == '[DONE]') return;
    final json = eventJson(event);
    final index = json.integer('output_index') ?? 0;
    switch (json.str('type') ?? event.name) {
      case 'response.created' || 'response.in_progress':
        _draft.start(json.object('response')?.text('id'));
      case 'response.output_item.added':
        _slot(index, json.object('item') ?? const {});
      case 'response.output_text.delta':
        _say(json.str('delta') ?? '', _textSlot(index));
      case 'response.refusal.delta':
        _refused = true;
        _say(json.str('delta') ?? '', _textSlot(index));
      case 'response.reasoning_summary_part.added':
        if ((json.integer('summary_index') ?? 0) > 0) _draft.reasoningBreak();
      case 'response.reasoning_summary_text.delta' ||
          'response.reasoning_text.delta':
        _draft.reasoning(json.str('delta') ?? '');
      case 'response.function_call_arguments.delta':
        if (_items[index] case final ToolSlot slot) {
          slot.write(json.str('delta') ?? '');
        }
      case 'response.output_item.done':
        _finishItem(index, json.object('item') ?? const {});
      case 'response.completed' ||
          'response.done' ||
          'response.incomplete' ||
          'response.failed':
        _end(json.object('response') ?? const {}, json.str('type'));
      case 'error':
        throw streamError(ProviderError.fromJson(json), _call);
      case null:
        // Requests the plan refuses can end in a bare error object.
        if (json.containsKey('error') || json.containsKey('detail')) {
          throw streamError(ProviderError.fromJson(json), _call);
        }
        if (json.str('object') == 'response') _end(json, null);
    }
  }

  /// Two messages of one answer are two paragraphs. What stands between them is
  /// a piece of its own, because each message goes back as it came.
  void _say(String text, TextSlot slot) {
    if (text.isEmpty) return;
    final isNew = slot.buffer.isEmpty;
    if (isNew && _items.values.any((item) => _hasWords(item) && item != slot)) {
      final between = TextSlot();
      _draft.slots.insert(_draft.slots.indexOf(slot), between);
      _draft.text('\n\n', to: between);
    }
    _draft.text(text, to: slot);
  }

  static bool _hasWords(DraftSlot? slot) =>
      slot is TextSlot && '${slot.buffer}'.trim().isNotEmpty;

  /// Whether the answer has only remarks about the work, and the model itself
  /// marked them as such.
  bool get _isOnlyRemarks {
    final messages = _items.values.where(_hasWords);
    return messages.isNotEmpty &&
        messages.every((slot) => _remarks.contains(slot.attributes['phase']));
  }

  static const Set<String> _remarks = {'commentary', 'analysis'};

  TextSlot _textSlot(int index) {
    final known = _items[index];
    if (known is TextSlot) return known;
    final slot = _draft.add(TextSlot());
    _items[index] = slot;
    return slot;
  }

  DraftSlot? _slot(int index, JsonMap item) {
    final known = _items[index];
    if (known != null) return known;
    switch (item.str('type')) {
      case 'message':
        return _textSlot(index);
      case 'function_call':
        final slot = _draft.add(ToolSlot())..id = item.str('call_id') ?? '';
        final name = item.str('name') ?? '';
        _draft.announce(slot, name, _names.fromWire(name));
        return _items[index] = slot;
      case 'reasoning':
        return _items[index] = _draft.add(StateSlot({}));
      default:
        return null;
    }
  }

  void _finishItem(int index, JsonMap item) {
    if (!_finished.add(index)) return;
    switch (_slot(index, item)) {
      case final TextSlot slot:
        final text = _textOf(item);
        // Nothing was streamed, or the end got lost on the way.
        final shown = '${slot.buffer}';
        if (text.length > shown.length && text.startsWith(shown)) {
          _say(text.substring(shown.length), slot);
        }
        if (item['phase'] case final Object phase) {
          slot.attributes['phase'] = phase;
        }
      case final ToolSlot slot:
        slot.id = item.text('call_id') ?? slot.id;
        final arguments = item.str('arguments');
        if (arguments != null) {
          slot.arguments
            ..clear()
            ..write(arguments);
        }
      case StateSlot(:final json):
        // Without storage the id points to nothing, and the API refuses that
        // as well as fields it only ever sends.
        if (item['encrypted_content'] case final String sealed) {
          json.addAll({
            'type': 'reasoning',
            'summary': item['summary'] ?? const <Object?>[],
            'encrypted_content': sealed,
          });
        }
      case null:
        break;
    }
  }

  String _textOf(JsonMap item) => [
    for (final part in item.objects('content'))
      part.str('text') ?? part.str('refusal') ?? '',
  ].join();

  /// Reads the finished [response], which came with [event] or in place of a
  /// stream.
  void _end(JsonMap response, String? event) {
    final status = response.str('status');
    if (event == 'response.failed' || event == null && status == 'failed') {
      throw streamError(ProviderError.fromJson(response), _call);
    }
    _draft.start(response.text('id'));
    final output = response.objects('output');
    for (var i = 0; i < output.length; i++) {
      _finishItem(i, output[i]);
    }
    // Reasoning that never finished, or that came without its sealed part.
    _draft.slots.removeWhere((slot) => slot is StateSlot && slot.json.isEmpty);
    if (response.object('usage') case final JsonMap usage) {
      _usage = _readUsage(usage);
    }
    final isCut = event == 'response.incomplete' || status == 'incomplete';
    final reason = response.object('incomplete_details')?.text('reason');
    _finish = _refused || reason == 'content_filter'
        ? LlmFinish.contentFilter
        : isCut
        ? LlmFinish.length
        : LlmFinish.stop;
  }

  LlmUsage _readUsage(JsonMap usage) {
    final prompt = splitPrompt(
      usage.integer('input_tokens') ?? 0,
      usage.object('input_tokens_details') ?? const {},
    );
    return LlmUsage(
      input: prompt.input,
      output: usage.integer('output_tokens') ?? 0,
      cacheRead: prompt.cacheRead,
      cacheWrite: prompt.cacheWrite,
      reasoning:
          usage.object('output_tokens_details')?.integer('reasoning_tokens') ??
          0,
      calls: 1,
    );
  }

  @override
  bool get isLoop => _draft.isLoop;

  @override
  LlmCompleted complete() => _draft.complete(
    _finish ?? LlmFinish.stop,
    _usage,
    isUnfinished: _isOnlyRemarks,
  );
}
