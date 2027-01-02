import 'package:fc_core/fc_core.dart';

import '../model/event.dart';
import '../model/usage.dart';
import 'anthropic_decoder.dart';
import 'assistant_draft.dart';
import 'bedrock.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'tool_names.dart';
import 'transport.dart';

/// Decodes the events of `ConverseStream`.
final class BedrockDecoder implements StreamDecoder {
  BedrockDecoder(this._call, void Function(LlmEvent) emit)
    : _draft = AssistantDraft(_call, BedrockTransport.formatName, emit),
      _names = ToolNames(_call.request);

  final RouteCall _call;
  final AssistantDraft _draft;
  final ToolNames _names;
  final Map<int, DraftSlot> _blocks = {};
  LlmFinish? _finish;
  bool _sawUsage = false;
  LlmUsage _usage = const LlmUsage(calls: 1);

  @override
  bool get isComplete => _finish != null;

  @override
  bool get isFinal => _sawUsage && isComplete;

  @override
  void add(WireEvent event) {
    final name = event.name ?? '';
    if (name.startsWith(bedrockErrorPrefix)) {
      throw streamError(
        bedrockError(
          name.substring(bedrockErrorPrefix.length),
          tryDecodeJsonObject(event.data) ?? const {},
        ),
        _call,
      );
    }
    final json = eventJson(event);
    final index = json.integer('contentBlockIndex') ?? 0;
    switch (name) {
      case 'messageStart':
        _draft.start();
      case 'contentBlockStart':
        final tool = json.object('start')?.object('toolUse');
        if (tool == null) return;
        final slot = _draft.add(ToolSlot())..id = tool.str('toolUseId') ?? '';
        _blocks[index] = slot;
        final wireName = tool.str('name') ?? '';
        _draft.announce(slot, wireName, _names.fromWire(wireName));
      case 'contentBlockDelta':
        _addDelta(index, json.object('delta') ?? const {});
      case 'messageStop':
        _finish = claudeFinish(json.str('stopReason') ?? '', _draft);
      case 'metadata':
        _sawUsage = true;
        _usage = _readUsage(json.object('usage') ?? const {});
    }
  }

  /// Only tool calls announce themselves; text and reasoning blocks begin with
  /// their first delta.
  void _addDelta(int index, JsonMap delta) {
    if (delta.str('text') case final String text) {
      var slot = _blocks[index];
      if (slot is! TextSlot) slot = _blocks[index] = _draft.add(TextSlot());
      _draft.text(text, to: slot as TextSlot);
      return;
    }
    if (delta.object('toolUse') case final JsonMap tool) {
      if (_blocks[index] case final ToolSlot slot) {
        slot.write(tool.str('input') ?? '');
      }
      return;
    }
    final reasoning = delta.object('reasoningContent');
    if (reasoning == null) return;
    var slot = _blocks[index];
    if (slot is! StateSlot) slot = _blocks[index] = _draft.add(StateSlot({}));
    _addReasoning((slot as StateSlot).json, reasoning);
  }

  void _addReasoning(JsonMap block, JsonMap delta) {
    final redacted = delta['redactedContent'];
    if (redacted != null) {
      block['redactedContent'] = redacted;
      return;
    }
    final text = delta.str('text');
    final signature = delta.str('signature');
    final whole = block.object('reasoningText') ?? const {};
    block['reasoningText'] = {
      ...whole,
      if (text != null) 'text': '${whole.str('text') ?? ''}$text',
      if (signature != null)
        'signature': '${whole.str('signature') ?? ''}$signature',
      // Hidden thoughts come with a signature alone, yet the field is required.
      if (text == null && whole['text'] == null) 'text': '',
    };
    if (text != null) _draft.reasoning(text);
  }

  LlmUsage _readUsage(JsonMap usage) => LlmUsage(
    input: usage.integer('inputTokens') ?? 0,
    output: usage.integer('outputTokens') ?? 0,
    cacheRead: usage.integer('cacheReadInputTokens') ?? 0,
    cacheWrite: usage.integer('cacheWriteInputTokens') ?? 0,
    calls: 1,
  );

  @override
  bool get isLoop => _draft.isLoop;

  @override
  LlmCompleted complete() => _draft.complete(_finish ?? LlmFinish.stop, _usage);
}
