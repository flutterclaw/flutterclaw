import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../model/content.dart';
import '../model/live.dart';
import '../model/request.dart';
import '../model/usage.dart';
import '../transport/gemini.dart';
import '../transport/tool_names.dart';
import 'live_models.dart';

/// Where calls of [base], the address of an API, are taken. The version is part
/// of the name of the service.
Uri liveAddress(Uri base) {
  final segments = [
    for (final segment in base.pathSegments)
      if (segment.isNotEmpty) segment,
  ];
  final version = segments.isNotEmpty && RegExp(r'^v\d').hasMatch(segments.last)
      ? segments.removeLast()
      : 'v1beta';
  return base.replace(
    pathSegments: [
      ...segments,
      'ws',
      'google.ai.generativelanguage.$version.GenerativeService'
          '.BidiGenerateContent',
    ],
  );
}

/// Writes the messages of a call.
final class LiveEncoder {
  LiveEncoder(this._request, this._model, this._traits)
    : names = ToolNames(
        LlmRequest(
          models: [_model],
          system: SystemPrompt.none,
          messages: const [],
          tools: _request.tools,
          cancel: _request.cancel,
        ),
      );

  final LiveRequest _request;
  final ModelRef _model;
  final LiveTraits _traits;
  final ToolNames names;

  /// The first message. With a [handle], the call goes on where another
  /// connection left it.
  JsonMap setup({
    required bool announcesPast,
    required bool withLanguage,
    String? handle,
  }) {
    final voice = _request.voice;
    final language = withLanguage && _traits.takesLanguage
        ? _request.language
        : null;
    return {
      'setup': {
        'model': 'models/${geminiModelId(_model.model)}',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          if (voice != null || language != null)
            'speechConfig': {
              if (voice != null)
                'voiceConfig': {
                  'prebuiltVoiceConfig': {'voiceName': voice},
                },
              'languageCode': ?language,
            },
        },
        if (_request.system.isNotEmpty)
          'systemInstruction': {
            'parts': [_text(_request.system)],
          },
        if (_request.tools.isNotEmpty)
          'tools': [
            {
              'functionDeclarations': [
                for (final tool in _request.tools)
                  {
                    'name': names.toWire(tool.name),
                    'description': tool.description,
                    'parametersJsonSchema': tool.parameters,
                    if (_traits.waitsWhenAsked) 'behavior': 'BLOCKING',
                  },
              ],
            },
          ],
        'sessionResumption': {'handle': ?handle},
        // Without it, a call ends after a quarter of an hour.
        'contextWindowCompression': {
          'slidingWindow': const <String, Object?>{},
        },
        'inputAudioTranscription': const <String, Object?>{},
        'outputAudioTranscription': const <String, Object?>{},
        if (announcesPast && _traits.past == LivePast.announced)
          'historyConfig': {'initialHistoryInClientContent': true},
      },
    };
  }

  /// What was said before the call; null when there is nothing to send.
  JsonMap? past() {
    final messages = [
      for (final message in _request.history())
        if (message.role != LlmRole.tool && message.text.trim().isNotEmpty)
          message,
    ];
    switch (_traits.past) {
      case LivePast.announced when messages.isNotEmpty:
        return _content(_turns(messages), isComplete: true);
      case LivePast.turns when messages.isNotEmpty:
        return _content(_turns(messages), isComplete: false);
      case LivePast.notes when messages.isNotEmpty:
        final lines = [
          for (final message in messages)
            '${message.role == LlmRole.user ? 'User' : 'You'}: '
                '${message.text.trim()}',
        ].join('\n\n');
        return _content([
          _turn(
            'user',
            '[Earlier in this conversation, for your information. Do not '
                'answer it.]\n\n$lines\n\n[End of the earlier conversation]',
          ),
        ], isComplete: false);
      case _:
        return null;
    }
  }

  static List<JsonMap> _turns(List<LlmMessage> messages) => [
    for (final message in messages)
      _turn(
        message.role == LlmRole.user ? 'user' : 'model',
        message.text.trim(),
      ),
  ];

  static JsonMap _turn(String role, String text) => {
    'role': role,
    'parts': [_text(text)],
  };

  static JsonMap _content(List<JsonMap> turns, {required bool isComplete}) => {
    'clientContent': {
      if (turns.isNotEmpty) 'turns': turns,
      'turnComplete': isComplete,
    },
  };

  static JsonMap sound(Uint8List pcm) => {
    'realtimeInput': {
      'audio': {
        'data': base64Encode(pcm),
        'mimeType': 'audio/pcm;rate=$liveInputRate',
      },
    },
  };

  static JsonMap get endOfSound => {
    'realtimeInput': {'audioStreamEnd': true},
  };

  /// Null when the model cannot be told something without answering it.
  JsonMap? tell(String text, {required bool wantsAnswer}) => wantsAnswer
      ? {
          'realtimeInput': {'text': text},
        }
      : _traits.takesNotes
      ? _content([_turn('user', text)], isComplete: false)
      : null;

  JsonMap answer(List<ToolResultPart> results) => {
    'toolResponse': {
      'functionResponses': [
        for (final result in results)
          {
            'id': result.callId,
            'name': names.toWire(result.toolName),
            'response': {result.isError ? 'error' : 'output': wordsOf(result)},
          },
      ],
    },
  };

  /// A call carries words: of a picture it only says that there is one.
  static String wordsOf(ToolResultPart result) => [
    for (final part in result.parts)
      switch (part) {
        TextPart(:final text) => text,
        MediaPart(:final name, :final mimeType) =>
          '[${name ?? 'A file'} ($mimeType) cannot be seen during a voice '
              'call.]',
        _ => '',
      },
  ].where((text) => text.isNotEmpty).join('\n\n');
}

JsonMap _text(String text) => {'text': text};

/// The parts of one message of the server. It may hold several at once.
final class LiveMessage {
  LiveMessage(this._json);

  final JsonMap _json;

  late final JsonMap _content = _json.object('serverContent') ?? const {};

  bool get isReady => _json.containsKey('setupComplete');

  Iterable<Uint8List> get sound sync* {
    for (final part
        in _content.object('modelTurn')?.objects('parts') ??
            const <JsonMap>[]) {
      final data = part.object('inlineData');
      final bytes = data?.str('data');
      if (bytes == null ||
          !(data!.str('mimeType') ?? '').startsWith('audio/pcm')) {
        continue;
      }
      try {
        yield base64Decode(bytes);
      } on FormatException {
        continue; // One broken piece is a crackle, not the end of the call.
      }
    }
  }

  String? get heard => _words('inputTranscription');

  String? get said => _words('outputTranscription');

  String? _words(String name) {
    final text = _content.object(name)?.str('text');
    return text == null || text.isEmpty ? null : text;
  }

  bool get isInterrupted => _content.boolean('interrupted') ?? false;

  bool get isAnswered => _content.boolean('turnComplete') ?? false;

  /// The server is about to end this connection.
  bool get isLeaving => _json.containsKey('goAway');

  /// Where the call can be taken up again: null when nothing was said about it,
  /// and empty when it cannot at the moment.
  String? get handle {
    final update = _json.object('sessionResumptionUpdate');
    if (update == null) return null;
    return update.boolean('resumable') ?? false
        ? update.str('newHandle') ?? ''
        : '';
  }

  List<ToolCallPart> calls(ToolNames names) => [
    for (final call
        in _json.object('toolCall')?.objects('functionCalls') ??
            const <JsonMap>[])
      if (call.text('name') case final name?)
        ToolCallPart(
          id: call.text('id') ?? 'live_${randomHex(8)}',
          name: names.fromWire(name),
          argumentsJson: jsonEncode(call.object('args') ?? const {}),
        ),
  ];

  List<String> get cancelledCalls =>
      _json.object('toolCallCancellation')?.strings('ids') ?? const [];

  /// The tokens of the answer that is ending, and what they cost.
  ({LlmUsage usage, double costUsd})? usage(LiveTraits traits) {
    final json = _json.object('usageMetadata');
    if (json == null) return null;
    int count(String name) => json.integer(name) ?? 0;
    final cached = count('cachedContentTokenCount');
    final prompt = count('promptTokenCount') + count('toolUsePromptTokenCount');
    final thoughts = count('thoughtsTokenCount');
    final output = count('responseTokenCount') + thoughts;
    final soundIn = _soundTokens('promptTokensDetails', prompt);
    final soundOut = _soundTokens('responseTokensDetails', output);
    return (
      usage: LlmUsage(
        input: prompt > cached ? prompt - cached : 0,
        output: output,
        cacheRead: cached,
        reasoning: thoughts,
        calls: 1,
      ),
      costUsd:
          (soundIn * traits.sound.input +
              (prompt - soundIn) * traits.words.input +
              soundOut * traits.sound.output +
              (output - soundOut) * traits.words.output) /
          1000000,
    );
  }

  int _soundTokens(String name, int all) {
    final tokens = [
      for (final detail in _json.object('usageMetadata')!.objects(name))
        if (detail.str('modality') == 'AUDIO')
          detail.integer('tokenCount') ?? 0,
    ].fold(0, (sum, count) => sum + count);
    return tokens > all ? all : tokens;
  }
}
