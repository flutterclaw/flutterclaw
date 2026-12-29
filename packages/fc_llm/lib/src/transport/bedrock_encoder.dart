import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/request.dart';
import 'anthropic_encoder.dart';
import 'assistant_draft.dart';
import 'bedrock.dart';
import 'cache_plan.dart';
import 'claude_models.dart';
import 'media.dart';
import 'media_rules.dart';
import 'route_call.dart';
import 'tool_names.dart';
import 'turns.dart';

/// Builds the body of a Converse request.
final class BedrockEncoder {
  BedrockEncoder(this.call)
    : _names = ToolNames(call.request),
      _claude = ClaudeModel.tryParse(call.modelId),
      _plan =
          ClaudeModel.tryParse(call.modelId) != null ||
              call.modelId.contains('amazon.nova')
          ? CachePlan.of(call.request)
          : CachePlan.none,
      _content = ContentEncoder(
        model: call.model,
        text: _text,
        media: _media,
        rules: MediaRules.of(call.provider.wire, call.profile),
      );

  final RouteCall call;
  final ToolNames _names;
  final ClaudeModel? _claude;
  final CachePlan _plan;
  final ContentEncoder _content;

  LlmRequest get _request => call.request;

  Future<JsonMap> body() async {
    final controls = ClaudeControls.of(
      call,
      _claude,
      format: BedrockTransport.formatName,
    );
    // Bedrock stops after 4096 tokens unless told otherwise.
    final maxTokens = _claude != null
        ? controls.maxTokens
        : _request.maxOutputTokens ?? call.model.maxOutput;
    final temperature =
        call.model.supportsTemperature &&
            controls.thinking == null &&
            (_claude?.takesTemperature ?? true)
        ? claudeTemperature(_request.temperature, _claude)
        : null;
    final extra = {
      'thinking': ?controls.thinking,
      'output_config': ?controls.outputConfig,
    };
    final system = [
      for (final tier in [_request.system.stable, _request.system.context])
        if (tier.trim().isNotEmpty) ...[
          _text(tier),
          if (_plan.isActive) _cachePoint,
        ],
    ];
    return {
      if (system.isNotEmpty) 'system': system,
      'messages': await _messages(),
      if (_request.tools.isNotEmpty)
        'toolConfig': {
          'tools': [
            for (final tool in _request.tools)
              {
                'toolSpec': {
                  'name': _names.toWire(tool.name),
                  // An empty description is refused.
                  'description': tool.description.trim().isEmpty
                      ? tool.name
                      : tool.description,
                  'inputSchema': {'json': tool.parameters},
                },
              },
          ],
        },
      if (maxTokens != null || temperature != null)
        'inferenceConfig': {
          'maxTokens': ?maxTokens,
          'temperature': ?temperature,
        },
      if (extra.isNotEmpty) 'additionalModelRequestFields': extra,
    };
  }

  JsonMap get _cachePoint => {
    'cachePoint': {
      'type': 'default',
      if (_plan.hour && _claude != null) 'ttl': '1h',
    },
  };

  Future<List<JsonMap>> _messages() async {
    final out = <JsonMap>[];
    for (var i = 0; i < _request.messages.length; i++) {
      final message = _request.messages[i];
      final isAssistant = message.role == LlmRole.assistant;
      out.add({
        'role': isAssistant ? 'assistant' : 'user',
        'content': switch (message.role) {
          LlmRole.user => await _user(message.parts),
          LlmRole.assistant => _assistant(i, message),
          LlmRole.tool => [
            for (final part in message.parts)
              if (part is ToolResultPart) await _toolResult(part),
          ],
        },
      });
    }
    final turns = startAndEndWithUser(mergeTurns(out, 'content'), _text);
    if (_plan.isActive) {
      bool canCarry(int i) =>
          !turns[i].objects('content').last.containsKey('reasoningContent');
      for (final i in _plan.tail(turns.length, canCarry)) {
        turns[i]['content'] = [...turns[i].list('content'), _cachePoint];
      }
    }
    return turns;
  }

  Future<List<JsonMap>> _user(List<ContentPart> parts) async {
    final blocks = await _content.encode(parts);
    final hasDocument = blocks.any((block) => block.containsKey('document'));
    final hasText = blocks.any((block) => block.containsKey('text'));
    return [
      ...blocks,
      // A document without any text next to it is refused.
      if (hasDocument && !hasText) _text('(Document attached.)'),
    ];
  }

  List<JsonMap> _assistant(int index, LlmMessage message) => [
    for (final step in replaySteps(
      message,
      call.replayOf(index, BedrockTransport.formatName),
    ))
      ...switch (step) {
        StateStep(:final json) => [
          {'reasoningContent': json},
        ],
        PartStep(part: TextPart(:final text)) => [
          if (text.trim().isNotEmpty) _text(text),
        ],
        PartStep(part: final ToolCallPart part) => [
          {
            'toolUse': {
              'toolUseId': claudeToolId(part.id),
              'name': _names.toWire(part.name),
              'input': toolArguments(part),
            },
          },
        ],
        PartStep() => const [],
      },
  ];

  Future<JsonMap> _toolResult(ToolResultPart part) async {
    final blocks = await _content.encode(part.parts);
    return {
      'toolResult': {
        'toolUseId': claudeToolId(part.callId),
        'content': blocks.isEmpty ? [_text('(no output)')] : blocks,
        if (part.isError) 'status': 'error',
      },
    };
  }
}

JsonMap _text(String text) => {'text': text};

JsonMap _media(MediaPart part, String base64) => part.isPdf
    ? {
        'document': {
          'format': 'pdf',
          // Only some characters are allowed in names, and the model could
          // take a name for an instruction.
          'name':
              'document-${part.blob.sha256.padRight(8, '0').substring(0, 8)}',
          'source': {'bytes': base64},
        },
      }
    : {
        'image': {
          'format': part.mimeType.split('/').last,
          'source': {'bytes': base64},
        },
      };
