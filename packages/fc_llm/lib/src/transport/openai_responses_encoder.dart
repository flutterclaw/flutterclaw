import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import 'assistant_draft.dart';
import 'effort.dart';
import 'media.dart';
import 'media_rules.dart';
import 'openai_chat.dart';
import 'openai_responses.dart';
import 'route_call.dart';
import 'tool_names.dart';

/// Builds the body of a Responses request.
final class OpenAiResponsesEncoder {
  OpenAiResponsesEncoder(this.call)
    : _names = ToolNames(
        call.request,
        reserved: call.profile.reservedToolNames,
      ),
      _content = ContentEncoder(
        model: call.model,
        text: _text,
        media: _media,
        rules: MediaRules.of(call.provider.wire, call.profile),
      );

  /// The ChatGPT plan accepts functions only inside a namespace.
  static const String planNamespace = 'flutterclaw';

  /// OpenAI refuses less.
  static const int _minOutputTokens = 16;

  final RouteCall call;
  final ToolNames _names;
  final ContentEncoder _content;

  LlmRequest get _request => call.request;
  bool get _isOpenAi => call.profile.id == 'openai';
  bool get _isXai => call.profile.id == 'xai';

  Future<JsonMap> body() async {
    final isPlan = call.isChatGptPlan;
    final limit = call.answerLimit;
    return {
      'model': call.modelId,
      if (_request.system.full.isNotEmpty) 'instructions': _request.system.full,
      'input': await _input(),
      if (_request.tools.isNotEmpty) 'tools': _tools(isPlan),
      'store': false,
      'stream': true,
      if (_reasons) ...{
        'reasoning': ?_reasoning(),
        if (_isOpenAi || _isXai)
          'include': const ['reasoning.encrypted_content'],
      },
      if (!isPlan) ...{
        if (limit != null) 'max_output_tokens': max(limit, _minOutputTokens),
        if (call.model.supportsTemperature)
          'temperature': ?_request.temperature,
      },
      if (call.profile.affinity != CacheAffinity.none)
        'prompt_cache_key': ?affinityKey(_request.sessionId),
    };
  }

  List<JsonMap> _tools(bool isPlan) {
    final functions = [
      for (final tool in _request.tools)
        {
          'type': 'function',
          'name': _names.toWire(tool.name),
          'description': tool.description,
          'strict': false,
          'parameters': tool.parameters,
        },
    ];
    if (!isPlan) return functions;
    return [
      {
        'type': 'namespace',
        'name': planNamespace,
        'description': 'Tools of the FlutterClaw app on the device.',
        'tools': functions,
      },
    ];
  }

  static final RegExp _reasoningIds = RegExp(
    r'^(?:o\d|gpt-[5-9]|grok-(?:[5-9]|4\.\d|build))',
  );

  /// Asking for encrypted reasoning is an error on models without any.
  bool get _reasons =>
      call.model.efforts.isNotEmpty ||
      call.model.isEstimate && _reasoningIds.hasMatch(call.modelId);

  JsonMap? _reasoning() {
    if (call.leaveReasoningAlone) return null;
    final wanted = call.effort;
    final levels = call.model.efforts;
    final effort = wanted == null || levels.isEmpty
        ? null
        : nearestEffort(wanted, levels);
    final json = {
      'effort': ?effort?.name,
      if (_isOpenAi && effort != ReasoningEffort.none) 'summary': 'auto',
    };
    return json.isEmpty ? null : json;
  }

  Future<List<JsonMap>> _input() async {
    final out = <JsonMap>[];
    final ids = _CallIds();
    for (var i = 0; i < _request.messages.length; i++) {
      final message = _request.messages[i];
      switch (message.role) {
        case LlmRole.user:
          final content = await _content.encode(message.parts);
          if (content.isNotEmpty) out.add({'role': 'user', 'content': content});
        case LlmRole.assistant:
          _assistant(i, message, ids, out);
        case LlmRole.tool:
          for (final part in message.parts) {
            if (part is ToolResultPart) out.add(await _toolResult(part, ids));
          }
      }
    }
    return out;
  }

  void _assistant(
    int index,
    LlmMessage message,
    _CallIds ids,
    List<JsonMap> out,
  ) {
    final steps = replaySteps(
      message,
      call.replayOf(index, OpenAiResponsesTransport.formatName),
    );
    for (final step in steps) {
      switch (step) {
        case StateStep(:final json):
          out.add(json);
        case PartStep(part: TextPart(:final text), :final attributes):
          if (text.trim().isEmpty) continue;
          out.add({
            'type': 'message',
            'role': 'assistant',
            'content': [
              {'type': 'output_text', 'text': text},
            ],
            'phase': ?attributes['phase'],
          });
        case PartStep(part: final ToolCallPart part):
          out.add({
            'type': 'function_call',
            'call_id': ids.open(part.id),
            if (call.isChatGptPlan) 'namespace': planNamespace,
            'name': _names.toWire(part.name),
            'arguments': toolArgumentsText(part),
          });
        case PartStep():
          break;
      }
    }
  }

  Future<JsonMap> _toolResult(ToolResultPart part, _CallIds ids) async {
    final blocks = await _content.encode(part.parts);
    final onlyText = blocks.every((block) => block['type'] == 'input_text');
    return {
      'type': 'function_call_output',
      'call_id': ids.close(part.callId),
      'output': blocks.isEmpty
          ? '(no output)'
          : onlyText
          ? blocks.map((block) => block['text']).join('\n\n')
          : blocks,
    };
  }
}

/// Call ids for one request. The API limits their length and refuses a
/// request that uses one twice, which histories from other providers do.
final class _CallIds {
  final Set<String> _used = {};
  final Map<String, List<String>> _open = {};

  String open(String id) {
    final base = id.length <= 64
        ? id
        : 'call_${sha256.convert(id.codeUnits)}'.substring(0, 40);
    var wire = base;
    for (var n = 2; !_used.add(wire); n++) {
      final suffix = '_dup$n';
      wire =
          '${base.substring(0, min(base.length, 64 - suffix.length))}$suffix';
    }
    (_open[id] ??= []).add(wire);
    return wire;
  }

  /// The oldest call with [id] that has no result yet.
  String close(String id) {
    final waiting = _open[id];
    if (waiting == null || waiting.isEmpty) return id;
    return waiting.length == 1 ? waiting.first : waiting.removeAt(0);
  }
}

JsonMap _text(String text) => {'type': 'input_text', 'text': text};

JsonMap _media(MediaPart part, String base64) => part.isPdf
    ? {
        'type': 'input_file',
        'filename': part.name ?? 'document.pdf',
        'file_data': dataUrl(part, base64),
      }
    : {
        'type': 'input_image',
        // With `auto` the newer models count a photo in its full size.
        'detail': 'high',
        'image_url': dataUrl(part, base64),
      };
