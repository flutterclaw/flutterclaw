import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../error/provider_error.dart';
import '../http/safe_text.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../model/usage.dart';
import 'assistant_draft.dart';
import 'gemini.dart';
import 'route_call.dart';
import 'sse_events.dart';
import 'tool_names.dart';
import 'transport.dart';

/// Decodes a `streamGenerateContent` stream.
final class GeminiDecoder implements StreamDecoder {
  GeminiDecoder(this._call, void Function(LlmEvent) emit)
    : _draft = AssistantDraft(_call, GeminiTransport.formatName, emit),
      _names = ToolNames(_call.request);

  final RouteCall _call;
  final AssistantDraft _draft;
  final ToolNames _names;
  LlmFinish? _finish;
  LlmUsage _usage = const LlmUsage(calls: 1);

  @override
  bool get isComplete => _finish != null;

  @override
  bool get isFinal => false;

  @override
  void add(WireEvent event) {
    final json = eventJson(event);
    if (json.containsKey('error')) {
      throw streamError(ProviderError.fromJson(json), _call);
    }
    final usage = json.object('usageMetadata');
    if (usage != null) _usage = _readUsage(usage);
    final blocked = json.object('promptFeedback')?.text('blockReason');
    if (blocked != null) {
      throw LlmException(
        LlmFailure.contentPolicy,
        'Google refused the request ($blocked).',
        code: blocked,
      );
    }
    final candidate = json.objects('candidates').firstOrNull;
    if (candidate == null) return;
    _draft.start(json.text('responseId'));
    for (final part
        in candidate.object('content')?.objects('parts') ?? const <JsonMap>[]) {
      _readPart(part);
    }
    final reason = candidate.text('finishReason');
    if (reason != null) _finish = _readFinish(reason, candidate);
  }

  void _readPart(JsonMap part) {
    final signature = part['thoughtSignature'];
    final call = part.object('functionCall');
    if (call != null) {
      final slot = _draft.add(ToolSlot())
        ..id = call.str('id') ?? ''
        ..arguments.write(jsonEncode(call.object('args') ?? const {}));
      if (signature != null) slot.attributes['thoughtSignature'] = signature;
      final name = call.str('name') ?? '';
      _draft.announce(slot, name, _names.fromWire(name));
      return;
    }
    final text = part.str('text');
    if (part.flag('thought')) {
      _draft.reasoning(text ?? '');
      return;
    }
    if (text == null && signature == null) return;
    // A signature belongs to exactly the part it came with, which may be
    // empty. Joining it with other text would make it invalid.
    final last = _draft.slots.lastOrNull;
    final continues =
        last is TextSlot && last.attributes.isEmpty && signature == null;
    final slot = continues ? last : _draft.add(TextSlot());
    if (signature != null) slot.attributes['thoughtSignature'] = signature;
    _draft.text(text ?? '', to: slot);
  }

  LlmFinish _readFinish(String reason, JsonMap candidate) => switch (reason) {
    'MAX_TOKENS' || 'CONTINUATION' => LlmFinish.length,
    'SAFETY' ||
    'RECITATION' ||
    'LANGUAGE' ||
    'BLOCKLIST' ||
    'PROHIBITED_CONTENT' ||
    'SPII' ||
    'IMAGE_SAFETY' ||
    'IMAGE_PROHIBITED_CONTENT' ||
    'ESCALATION' => LlmFinish.contentFilter,
    'MISSING_THOUGHT_SIGNATURE' => throw LlmException(
      LlmFailure.replayInvalid,
      'Google misses a signature in the conversation.',
      code: reason,
    ),
    'MALFORMED_FUNCTION_CALL' ||
    'UNEXPECTED_TOOL_CALL' ||
    'TOO_MANY_TOOL_CALLS' ||
    'MALFORMED_RESPONSE' => throw LlmException(
      LlmFailure.serverError,
      'The model wrote an invalid tool call. '
              '${safeText(candidate.str('finishMessage') ?? '', limit: 200)}'
          .trim(),
      code: reason,
    ),
    _ => LlmFinish.stop,
  };

  LlmUsage _readUsage(JsonMap usage) {
    final prompt =
        (usage.integer('promptTokenCount') ?? 0) +
        (usage.integer('toolUsePromptTokenCount') ?? 0);
    final cached = usage.integer('cachedContentTokenCount') ?? 0;
    final thoughts = usage.integer('thoughtsTokenCount') ?? 0;
    return LlmUsage(
      input: prompt < cached ? 0 : prompt - cached,
      output: (usage.integer('candidatesTokenCount') ?? 0) + thoughts,
      cacheRead: cached,
      reasoning: thoughts,
      calls: 1,
    );
  }

  @override
  bool get isLoop => _draft.isLoop;

  @override
  LlmCompleted complete() => _draft.complete(_finish ?? LlmFinish.stop, _usage);
}
