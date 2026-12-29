import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/request.dart';
import 'anthropic.dart';
import 'assistant_draft.dart';
import 'cache_plan.dart';
import 'claude_models.dart';
import 'effort.dart';
import 'media.dart';
import 'media_rules.dart';
import 'route_call.dart';
import 'tool_names.dart';
import 'turns.dart';

/// Builds the body of a Messages request.
final class AnthropicEncoder {
  AnthropicEncoder(this.call)
    : _names = ToolNames(call.request),
      _plan = CachePlan.of(call.request),
      _content = ContentEncoder(
        model: call.model,
        text: _text,
        media: _media,
        rules: MediaRules.of(call.provider.wire, call.profile),
      );

  final RouteCall call;
  final ToolNames _names;
  final CachePlan _plan;
  final ContentEncoder _content;

  LlmRequest get _request => call.request;
  bool get _isOfficial => call.profile.id == 'anthropic';

  Future<JsonMap> body() async {
    final claude = ClaudeModel.tryParse(call.modelId);
    final controls = ClaudeControls.of(
      call,
      claude,
      format: AnthropicTransport.formatName,
    );
    final system = _request.system;
    return {
      'model': call.modelId,
      'max_tokens': controls.maxTokens,
      'system': ?_system(system),
      if (_request.tools.isNotEmpty)
        'tools': [
          for (final tool in _request.tools)
            {
              'name': _names.toWire(tool.name),
              'description': tool.description,
              'input_schema': tool.parameters,
              // Without it, long arguments arrive in one burst after a silence
              // that looks like a dead connection.
              if (_isOfficial) 'eager_input_streaming': true,
            },
        ],
      'messages': await _messages(),
      'thinking': ?controls.thinking,
      'output_config': ?controls.outputConfig,
      if (!_isOfficial &&
          call.model.supportsTemperature &&
          controls.thinking == null &&
          (claude?.takesTemperature ?? true))
        'temperature': ?claudeTemperature(_request.temperature, claude),
      'stream': true,
    };
  }

  List<JsonMap>? _system(SystemPrompt system) {
    final tiers = [
      system.stable,
      system.context,
    ].where((tier) => tier.trim().isNotEmpty);
    if (tiers.isEmpty) return null;
    return [
      for (final tier in tiers)
        {..._text(tier), if (_plan.isActive) 'cache_control': _plan.marker},
    ];
  }

  Future<List<JsonMap>> _messages() async {
    final out = <JsonMap>[];
    for (var i = 0; i < _request.messages.length; i++) {
      final message = _request.messages[i];
      final isAssistant = message.role == LlmRole.assistant;
      out.add({
        'role': isAssistant ? 'assistant' : 'user',
        'content': switch (message.role) {
          LlmRole.user => await _content.encode(message.parts),
          LlmRole.assistant => _assistant(i, message),
          LlmRole.tool => [
            for (final part in message.parts)
              if (part is ToolResultPart) await _toolResult(part),
          ],
        },
      });
    }
    final turns = startAndEndWithUser(mergeTurns(out, 'content'), _text);
    _mark(turns);
    return turns;
  }

  List<JsonMap> _assistant(int index, LlmMessage message) => [
    for (final step in replaySteps(
      message,
      call.replayOf(index, AnthropicTransport.formatName),
    ))
      ...switch (step) {
        StateStep(:final json) => [json],
        PartStep(part: TextPart(:final text)) => [
          if (text.trim().isNotEmpty) _text(text),
        ],
        PartStep(part: final ToolCallPart part) => [
          {
            'type': 'tool_use',
            'id': claudeToolId(part.id),
            'name': _names.toWire(part.name),
            'input': toolArguments(part),
          },
        ],
        PartStep() => const [],
      },
  ];

  Future<JsonMap> _toolResult(ToolResultPart part) async {
    final blocks = await _content.encode(part.parts);
    return {
      'type': 'tool_result',
      'tool_use_id': claudeToolId(part.callId),
      if (blocks.isNotEmpty) 'content': blocks,
      if (part.isError) 'is_error': true,
    };
  }

  void _mark(List<JsonMap> messages) {
    if (!_plan.isActive) return;
    // A thinking block cannot carry a marker.
    bool canCarry(JsonMap block) => !'${block['type']}'.contains('thinking');
    final marked = _plan.tail(
      messages.length,
      (i) => canCarry(messages[i].objects('content').last),
    );
    for (final i in marked) {
      final blocks = messages[i].objects('content');
      messages[i]['content'] = [
        ...blocks.take(blocks.length - 1),
        {...blocks.last, 'cache_control': _plan.marker},
      ];
    }
  }
}

final RegExp _notInId = RegExp('[^A-Za-z0-9_-]');

/// Ids made by other providers can hold characters Claude refuses, or be
/// longer than the 64 it takes.
String claudeToolId(String id) {
  final clean = id.replaceAll(_notInId, '_');
  if (clean.length <= 64) return clean;
  final digest = '${sha256.convert(id.codeUnits)}'.substring(0, 24);
  return '${clean.substring(0, 39)}_$digest';
}

JsonMap _text(String text) => {'type': 'text', 'text': text};

JsonMap _media(MediaPart part, String base64) => {
  'type': part.isPdf ? 'document' : 'image',
  'source': {'type': 'base64', 'media_type': part.mimeType, 'data': base64},
  if (part.isPdf) 'title': ?part.name,
};

/// Output limit, thinking and effort for a Claude model, on Anthropic's own
/// API and on Bedrock.
final class ClaudeControls {
  const ClaudeControls._(this.maxTokens, this.thinking, this.effort);

  /// [format] is the replay format of the transport that asks.
  factory ClaudeControls.of(
    RouteCall call,
    ClaudeModel? claude, {
    required String format,
  }) {
    final ceiling = call.model.maxOutput ?? _defaultMaxTokens;
    final wantedTokens = call.request.maxOutputTokens;
    final maxTokens = wantedTokens == null
        ? ceiling
        : min(wantedTokens, ceiling);
    final wanted = call.effort;
    if (claude == null || call.leaveReasoningAlone) {
      return ClaudeControls._(maxTokens, null, null);
    }
    if (claude.thinking == ClaudeThinking.budget) {
      final budget = wanted == null ? 0 : ClaudeModel.budgetFor(wanted);
      // The budget is part of the limit and must stay below it. A small limit
      // asks for a short answer, not for one without room.
      final fits = min(budget, maxTokens - _minAnswer);
      return ClaudeControls._(
        maxTokens,
        fits < _minBudget || _isInsideForeignLoop(call, format)
            ? null
            : {'type': 'enabled', 'budget_tokens': fits},
        null,
      );
    }
    if (wanted == null) {
      return ClaudeControls._(
        maxTokens,
        claude.thinksByDefault ? _adaptive : null,
        null,
      );
    }
    final off = claude.thinkingOff;
    if (wanted == ReasoningEffort.none && off != null) {
      return ClaudeControls._(maxTokens, off, null);
    }
    final levels = call.model.efforts.where((e) => e != ReasoningEffort.none);
    final effort = nearestEffort(wanted, levels.isEmpty ? _allLevels : levels);
    return ClaudeControls._(maxTokens, _adaptive, effort);
  }

  /// Whether the last answer called tools without thinking first, as far as
  /// this provider can tell: another model made the calls, or its thoughts were
  /// dropped. Models with a budget refuse to begin thinking before the next
  /// message of the user.
  static bool _isInsideForeignLoop(RouteCall call, String format) {
    final messages = call.request.messages;
    final last = messages.lastIndexWhere((m) => m.role == LlmRole.assistant);
    if (last < 0 || messages[last].toolCalls.isEmpty) return false;
    final state = call.replayOf(last, format)?.items.firstOrNull;
    return state?.object('state') == null;
  }

  static const int _defaultMaxTokens = 32000;
  static const int _minBudget = 1024;
  static const int _minAnswer = 1024;
  static const JsonMap _adaptive = {
    'type': 'adaptive',
    'display': 'summarized',
  };
  static const List<ReasoningEffort> _allLevels = [
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
  ];

  final int maxTokens;
  final JsonMap? thinking;
  final ReasoningEffort? effort;

  JsonMap? get outputConfig => switch (effort) {
    null => null,
    final level => {'effort': level.name},
  };
}
