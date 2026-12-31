import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import 'assistant_draft.dart';
import 'cache_plan.dart';
import 'claude_models.dart';
import 'effort.dart';
import 'media.dart';
import 'media_rules.dart';
import 'openai_chat.dart';
import 'route_call.dart';
import 'tool_names.dart';

/// Builds the body of a chat-completions request.
final class OpenAiChatEncoder {
  OpenAiChatEncoder(this.call)
    : _names = ToolNames(
        call.request,
        reserved: call.profile.reservedToolNames,
      ),
      _content = ContentEncoder(
        model: call.model,
        text: _text,
        media: (part, base64) => _media(call.profile, part, base64),
        rules: MediaRules.of(call.provider.wire, call.profile),
      ),
      _plan = _cachePlan(call);

  final RouteCall call;
  final ToolNames _names;
  final ContentEncoder _content;
  final CachePlan _plan;

  LlmRequest get _request => call.request;
  ProviderProfile get _profile => call.profile;

  Map<String, String> get headers => {
    if (_isGrok) 'x-grok-conv-id': ?affinityKey(_request.sessionId),
    if (_profile.affinity == CacheAffinity.openCodeHeader)
      'x-opencode-session': affinityKey(_request.sessionId) ?? 'flutterclaw',
  };

  bool get _isGrok =>
      _profile.affinity == CacheAffinity.grokHeader ||
      _profile.id == 'openrouter' && call.modelId.startsWith('x-ai/grok');

  Future<JsonMap> body() async {
    final affinity = affinityKey(_request.sessionId);
    return {
      'model': call.modelId,
      'messages': await _messages(),
      if (_request.tools.isNotEmpty)
        'tools': [
          for (final tool in _request.tools)
            {
              'type': 'function',
              'function': {
                'name': _names.toWire(tool.name),
                'description': tool.description,
                'parameters': tool.parameters,
              },
            },
        ],
      'stream': true,
      if (_profile.sendsStreamOptions)
        'stream_options': {'include_usage': true},
      _profile.maxTokensField: ?_request.maxOutputTokens,
      if (call.model.supportsTemperature) 'temperature': ?_request.temperature,
      ..._reasoning(),
      if (_profile.affinity == CacheAffinity.promptCacheKey)
        'prompt_cache_key': ?affinity,
      if (_profile.affinity == CacheAffinity.sessionId) 'session_id': ?affinity,
    };
  }

  JsonMap _reasoning() {
    final wanted = call.effort;
    // Guessing on an unknown model risks a refused request.
    if (wanted == null || call.model.isEstimate) return const {};
    final effort = nearestEffort(wanted, call.model.efforts);
    if (effort == null) return const {};
    final off = effort == ReasoningEffort.none;
    return switch (_profile.reasoning) {
      ReasoningStyle.none => const {},
      ReasoningStyle.effort => {'reasoning_effort': effort.name},
      ReasoningStyle.openRouter =>
        off
            ? {
                'reasoning': {'enabled': false},
              }
            : _claudeAlwaysThinks
            // These models refuse `reasoning` and read the effort from here.
            ? {'verbosity': effort.name}
            : {
                'reasoning': {'effort': effort.name},
              },
      ReasoningStyle.nous => {
        'reasoning': off
            ? {'enabled': false}
            : {'enabled': true, 'effort': effort.name},
      },
      ReasoningStyle.deepSeek => {
        'thinking': {'type': off ? 'disabled' : 'enabled'},
        if (!off) 'reasoning_effort': effort.name,
      },
    };
  }

  bool get _claudeAlwaysThinks {
    final claude = ClaudeModel.tryParse(call.modelId);
    return claude != null && claude.thinkingOff == null;
  }

  Future<List<JsonMap>> _messages() async {
    final out = <JsonMap>[?_system()];
    final messages = _request.messages;
    final media = <JsonMap>[];
    void flushMedia() {
      if (media.isEmpty) return;
      _addUser(out, [_text('Files returned by the tools:'), ...media]);
      media.clear();
    }

    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      if (message.role != LlmRole.tool) flushMedia();
      switch (message.role) {
        case LlmRole.user:
          _addUser(out, await _content.encode(message.parts));
        case LlmRole.assistant:
          final encoded = _assistant(i, message);
          if (encoded != null) out.add(encoded);
        case LlmRole.tool:
          for (final part in message.parts) {
            if (part is ToolResultPart) {
              out.add(await _toolResult(part, media));
            }
          }
      }
    }
    flushMedia();
    _mark(out);
    return out;
  }

  JsonMap? _system() {
    final system = _request.system;
    if (system.full.isEmpty) return null;
    if (!_plan.isActive) return {'role': 'system', 'content': system.full};
    return {
      'role': 'system',
      'content': [
        for (final tier in [system.stable, system.context])
          if (tier.isNotEmpty) {..._text(tier), 'cache_control': _plan.marker},
      ],
    };
  }

  /// Adds a user message, joining it with one right before it: many chat
  /// templates insist that roles alternate.
  void _addUser(List<JsonMap> out, List<JsonMap> blocks) {
    if (blocks.isEmpty) return;
    final last = out.lastOrNull;
    var all = blocks;
    if (last != null && last['role'] == 'user') {
      out.removeLast();
      all = [..._blocksOf(last['content']), ...blocks];
    }
    out.add({'role': 'user', 'content': _simplify(all)});
  }

  /// Plain text stays a string, which every server understands.
  Object _simplify(List<JsonMap> blocks) {
    if (_plan.isActive || blocks.any((block) => block['type'] != 'text')) {
      return blocks;
    }
    return blocks.map((block) => block['text']).join('\n\n');
  }

  List<JsonMap> _blocksOf(Object? content) => switch (content) {
    final String text => [_text(text)],
    final List<JsonMap> blocks => blocks,
    _ => const [],
  };

  JsonMap? _assistant(int index, LlmMessage message) {
    final calls = message.toolCalls.toList();
    final text = message.text;
    if (text.trim().isEmpty && calls.isEmpty) return null;
    return {
      'role': 'assistant',
      'content': text.trim().isEmpty ? null : _simplify([_text(text)]),
      ..._reasoningOf(
        index,
        usesTools: calls.isNotEmpty || _request.tools.isNotEmpty,
      ),
      if (calls.isNotEmpty)
        'tool_calls': [
          for (final part in calls)
            {
              'id': _toolId(part.id),
              'type': 'function',
              'function': {
                'name': _names.toWire(part.name),
                'arguments': toolArgumentsText(part),
              },
            },
        ],
    };
  }

  JsonMap _reasoningOf(int index, {required bool usesTools}) {
    if (_profile.replay == ReasoningReplay.none) return const {};
    final state = call.replayOf(index, OpenAiChatTransport.formatName);
    final json = state?.items.map((item) => item.object('state')).nonNulls;
    if (json != null && json.isNotEmpty) return json.first;
    // Once tools are involved, DeepSeek refuses every answer without the
    // field, also those another model gave earlier in the conversation.
    return _profile.replay == ReasoningReplay.content && usesTools
        ? const {'reasoning_content': ' '}
        : const {};
  }

  Future<JsonMap> _toolResult(ToolResultPart part, List<JsonMap> media) async {
    final blocks = await _content.encode(part.parts);
    final text = [
      for (final block in blocks)
        if (block['type'] == 'text') block,
    ];
    if (!_profile.takesMediaInToolResults) {
      media.addAll(blocks.where((block) => block['type'] != 'text'));
    }
    final shown = _profile.takesMediaInToolResults ? blocks : text;
    return {
      'role': 'tool',
      'tool_call_id': _toolId(part.callId),
      'content': shown.isEmpty
          ? _simplify([_text('(no output)')])
          : _simplify(shown),
    };
  }

  String _toolId(String id) {
    if (!_profile.shortToolIds || _shortId.hasMatch(id)) return id;
    return '${sha256.convert(id.codeUnits)}'.substring(0, 9);
  }

  static final RegExp _shortId = RegExp(r'^[A-Za-z0-9]{9}$');

  /// Puts a marker on the last block of the messages the plan selects.
  void _mark(List<JsonMap> messages) {
    if (!_plan.isActive) return;
    final marked = _plan.tail(
      messages.length,
      (i) =>
          messages[i]['role'] != 'system' &&
          _blocksOf(messages[i]['content']).isNotEmpty,
    );
    for (final i in marked) {
      final blocks = _blocksOf(messages[i]['content']);
      messages[i]['content'] = [
        ...blocks.take(blocks.length - 1),
        {...blocks.last, 'cache_control': _plan.marker},
      ];
    }
  }
}

CachePlan _cachePlan(RouteCall call) {
  if (!call.profile.marksCache) return CachePlan.none;
  final id = call.modelId.toLowerCase();
  final isQwen = id.contains('qwen');
  if (!isQwen && ClaudeModel.tryParse(id) == null) return CachePlan.none;
  return CachePlan.of(
    call.request,
    allowHour: !isQwen || call.profile.keepsQwenHourCache,
  );
}

JsonMap _text(String text) => {'type': 'text', 'text': text};

JsonMap _media(ProviderProfile profile, MediaPart part, String base64) {
  if (part.isImage) {
    return {
      'type': 'image_url',
      'image_url': {'url': dataUrl(part, base64)},
    };
  }
  if (part.isAudio) {
    return {
      'type': 'input_audio',
      'input_audio': switch (profile.audioStyle) {
        AudioStyle.format => {
          'data': base64,
          'format': audioFormat(part.mimeType),
        },
        AudioStyle.plain => base64,
      },
    };
  }
  if (profile.documents == DocumentStyle.url) {
    return {
      'type': 'document_url',
      'document_url': dataUrl(part, base64),
      'document_name': ?part.name,
    };
  }
  return {
    'type': 'file',
    'file': {
      'filename': part.name ?? 'document.pdf',
      'file_data': dataUrl(part, base64),
    },
  };
}
