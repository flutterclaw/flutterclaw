import 'package:fc_core/fc_core.dart';

import '../error/provider_error.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../model/usage.dart';
import 'anthropic.dart';
import 'assistant_draft.dart';
import 'finish_reasons.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'tool_names.dart';
import 'transport.dart';

/// Decodes a Messages stream.
final class AnthropicDecoder implements StreamDecoder {
  AnthropicDecoder(this._call, void Function(LlmEvent) emit)
    : _draft = AssistantDraft(_call, AnthropicTransport.formatName, emit),
      _names = ToolNames(_call.request);

  final RouteCall _call;
  final AssistantDraft _draft;
  final ToolNames _names;
  final Map<int, DraftSlot> _blocks = {};
  JsonMap _usage = const {};
  LlmFinish? _finish;
  bool _stopped = false;

  @override
  bool get isComplete => _stopped && _finish != null;

  @override
  bool get isFinal => isComplete;

  @override
  void add(WireEvent event) {
    final json = eventJson(event);
    switch (json.str('type') ?? event.name) {
      case 'message_start':
        final message = json.object('message') ?? const {};
        _draft.start(message.text('id'));
        _addUsage(message.object('usage'));
      case 'content_block_start':
        _startBlock(
          json.integer('index') ?? 0,
          json.object('content_block') ?? const {},
        );
      case 'content_block_delta':
        _addDelta(
          _blocks[json.integer('index') ?? 0],
          json.object('delta') ?? const {},
        );
      case 'message_delta':
        _addUsage(json.object('usage'));
        final reason = json.object('delta')?.text('stop_reason');
        if (reason != null) _finish = claudeFinish(reason, _draft);
      case 'message_stop':
        _stopped = true;
      case 'error':
        throw streamError(ProviderError.fromJson(json), _call);
    }
  }

  void _startBlock(int index, JsonMap block) {
    switch (block.str('type')) {
      case 'text':
        final slot = _blocks[index] = _draft.add(TextSlot());
        _draft.text(block.str('text') ?? '', to: slot as TextSlot);
      case 'tool_use':
        final slot = _draft.add(ToolSlot())..id = block.str('id') ?? '';
        _blocks[index] = slot;
        final name = block.str('name') ?? '';
        _draft.announce(slot, name, _names.fromWire(name));
      default:
        // Thinking, redacted thinking, and kinds that do not exist yet: all of
        // them must go back as they came.
        final thinking = block.str('thinking') ?? '';
        if (thinking.isNotEmpty) _draft.reasoning(thinking);
        _blocks[index] = _draft.add(StateSlot({...block}));
    }
  }

  void _addDelta(DraftSlot? slot, JsonMap delta) {
    switch ((slot, delta.str('type'))) {
      case (final TextSlot slot, 'text_delta'):
        _draft.text(delta.str('text') ?? '', to: slot);
      case (final ToolSlot slot, 'input_json_delta'):
        slot.write(delta.str('partial_json') ?? '');
      case (StateSlot(:final json), 'thinking_delta'):
        final text = delta.str('thinking') ?? '';
        json['thinking'] = '${json.str('thinking') ?? ''}$text';
        _draft.reasoning(text);
      case (StateSlot(:final json), 'signature_delta'):
        json['signature'] =
            '${json.str('signature') ?? ''}${delta.str('signature') ?? ''}';
    }
  }

  /// Later events repeat the counters with newer values, or leave them out.
  void _addUsage(JsonMap? usage) {
    if (usage != null) _usage = {..._usage, ...withoutNulls(usage)};
  }

  @override
  bool get isLoop => _draft.isLoop;

  @override
  LlmCompleted complete() => _draft.complete(
    _finish ?? LlmFinish.stop,
    LlmUsage(
      input: _usage.integer('input_tokens') ?? 0,
      output: _usage.integer('output_tokens') ?? 0,
      cacheRead: _usage.integer('cache_read_input_tokens') ?? 0,
      cacheWrite: _usage.integer('cache_creation_input_tokens') ?? 0,
      reasoning:
          _usage.object('output_tokens_details')?.integer('thinking_tokens') ??
          0,
      calls: 1,
    ),
  );
}

/// Translates a stop reason of Claude, on any platform. Throws an
/// [LlmException] if [draft] is not an answer.
LlmFinish claudeFinish(String reason, AssistantDraft draft) =>
    switch (reason.toLowerCase()) {
      'tool_use' => LlmFinish.toolCalls,
      'max_tokens' => LlmFinish.length,
      fullWindowReason => draft.fillWindow(),
      'refusal' ||
      'guardrail_intervened' ||
      'content_filtered' ||
      // Not of Claude, but of others that speak its format.
      'sensitive' => LlmFinish.contentFilter,
      // Nothing in such an answer may be used, but asking again can succeed.
      'schema_enforcement_failed' ||
      'malformed_model_output' ||
      'malformed_tool_use' => throw LlmException(
        LlmFailure.serverError,
        'The model wrote a tool call that does not match its definition.',
        code: reason,
      ),
      final word when isBrokenOff(word) => throw LlmException(
        LlmFailure.serverError,
        brokenOffMessage,
        code: reason,
      ),
      _ => LlmFinish.stop,
    };
