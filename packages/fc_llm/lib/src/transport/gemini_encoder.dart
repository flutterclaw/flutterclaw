import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/request.dart';
import 'assistant_draft.dart';
import 'effort.dart';
import 'gemini.dart';
import 'media.dart';
import 'media_rules.dart';
import 'route_call.dart';
import 'tool_names.dart';
import 'turns.dart';

/// Builds the body of a `streamGenerateContent` request.
final class GeminiEncoder {
  GeminiEncoder(this.call)
    : _names = ToolNames(call.request),
      _version = geminiVersion(call.modelId),
      _content = ContentEncoder(
        model: call.model,
        text: _text,
        media: _media,
        rules: MediaRules.of(call.provider.wire, call.profile),
      );

  final RouteCall call;
  final ToolNames _names;
  final ContentEncoder _content;
  final double _version;

  LlmRequest get _request => call.request;

  Future<JsonMap> body() async {
    final config = {
      'maxOutputTokens': ?call.answerLimit,
      if (_version < 3.6) 'temperature': ?_request.temperature,
      'thinkingConfig': ?_thinking(),
    };
    return {
      if (_request.system.full.isNotEmpty)
        'systemInstruction': {
          'parts': [
            for (final tier in [
              _request.system.stable,
              _request.system.context,
            ])
              if (tier.isNotEmpty) _text(tier),
          ],
        },
      'contents': await _contents(),
      if (_request.tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': [
              for (final tool in _request.tools)
                {
                  'name': _names.toWire(tool.name),
                  'description': tool.description,
                  'parametersJsonSchema': tool.parameters,
                },
            ],
          },
        ],
      if (config.isNotEmpty) 'generationConfig': config,
    };
  }

  bool get _isGemma4 =>
      call.modelId.startsWith('gemma-4') || call.modelId.startsWith('gemma4');

  JsonMap? _thinking() {
    if (call.leaveReasoningAlone || call.model.efforts.isEmpty) return null;
    final wanted = call.effort;
    if (wanted == null) return const {'includeThoughts': true};
    final off = wanted == ReasoningEffort.none;
    if (_version < 3) {
      if (off) {
        // The Pro models cannot stop thinking; this is their minimum.
        final least = call.modelId.contains('pro') ? 128 : 0;
        return {'thinkingBudget': least};
      }
      return {
        'includeThoughts': true,
        'thinkingBudget': switch (wanted) {
          ReasoningEffort.none || ReasoningEffort.minimal => 512,
          ReasoningEffort.low => 2048,
          ReasoningEffort.medium => 8192,
          // Minus one lets the model decide.
          _ => -1,
        },
      };
    }
    if (_isGemma4) {
      // It has two levels. The lower one is no thinking at all, and every other
      // word is an error.
      final isHigh = wanted.index >= ReasoningEffort.high.index;
      return {
        'includeThoughts': isHigh,
        'thinkingLevel': isHigh ? 'high' : 'minimal',
      };
    }
    final levels = call.model.efforts.where((e) => e != ReasoningEffort.none);
    final level = nearestEffort(wanted, levels);
    return {'includeThoughts': !off, 'thinkingLevel': ?level?.name};
  }

  Future<List<JsonMap>> _contents() async {
    final out = <JsonMap>[];
    for (var i = 0; i < _request.messages.length; i++) {
      final message = _request.messages[i];
      out.add({
        'role': message.role == LlmRole.assistant ? 'model' : 'user',
        'parts': switch (message.role) {
          LlmRole.user => await _content.encode(message.parts),
          LlmRole.assistant => _assistant(i, message),
          LlmRole.tool => [
            for (final part in message.parts)
              if (part is ToolResultPart) ...await _toolResult(part),
          ],
        },
      });
    }
    final turns = mergeTurns(out, 'parts');
    return [
      if (turns.firstOrNull?['role'] == 'model')
        {
          'role': 'user',
          'parts': [_text('(The conversation starts here.)')],
        },
      ...turns,
    ];
  }

  List<JsonMap> _assistant(int index, LlmMessage message) {
    final state = call.replayOf(index, GeminiTransport.formatName);
    final out = <JsonMap>[];
    var isFirstCall = true;
    for (final step in replaySteps(message, state)) {
      switch (step) {
        case StateStep(:final json):
          out.add(json);
        case PartStep(part: TextPart(:final text), :final attributes):
          final signature = attributes['thoughtSignature'];
          if (text.isEmpty && signature == null) continue;
          out.add({..._text(text), 'thoughtSignature': ?signature});
        case PartStep(part: final ToolCallPart part, :final attributes):
          out.add({
            'functionCall': {
              'id': part.id,
              'name': _names.toWire(part.name),
              'args': toolArguments(part),
            },
            'thoughtSignature':
                ?attributes['thoughtSignature'] ??
                (isFirstCall && _version >= 3 ? _foreignSignature : null),
          });
          isFirstCall = false;
        case PartStep():
          break;
      }
    }
    return out;
  }

  /// Documented by Google for calls that another model made. Without it the
  /// request is refused.
  static const String _foreignSignature = 'skip_thought_signature_validator';

  /// What Google reads inside a function response. Other files follow it.
  static const Set<String> _typesInResults = {
    'image/png',
    'image/jpeg',
    'image/webp',
    'application/pdf',
  };

  Future<List<JsonMap>> _toolResult(ToolResultPart part) async {
    final blocks = await _content.encode(part.parts);
    final text = [
      for (final block in blocks)
        if (block['text'] case final String text) text,
    ].join('\n\n');
    final nested = <JsonMap>[];
    final separate = <JsonMap>[];
    for (final block in blocks) {
      final type = block.object('inlineData')?.str('mimeType');
      if (type == null) continue;
      final fits = _version >= 3 && _typesInResults.contains(type);
      (fits ? nested : separate).add(block);
    }
    return [
      {
        'functionResponse': {
          'id': part.callId,
          'name': _names.toWire(part.toolName),
          'response': {part.isError ? 'error' : 'output': text},
          if (nested.isNotEmpty) 'parts': nested,
        },
      },
      ...separate,
    ];
  }
}

JsonMap _text(String text) => {'text': text};

JsonMap _media(MediaPart part, String base64) => {
  'inlineData': {'mimeType': _typeOf(part), 'data': base64},
};

/// Gemini has its own name for the format of voice notes on Apple devices.
String _typeOf(MediaPart part) => switch (part.mimeType) {
  'audio/mp4' || 'audio/x-m4a' => 'audio/m4a',
  final other => other,
};
