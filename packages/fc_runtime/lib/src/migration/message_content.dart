import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import 'legacy_lines.dart';
import 'media_writer.dart';

/// What a message of version 1 says, in the terms of version 2.
final class LegacyContent {
  const LegacyContent(this.text, [this.media = const []]);

  /// [content] is a text or a list of blocks. A block of a kind nobody ever
  /// wrote is left out.
  factory LegacyContent.of(Object? content, LiftedFiles files) {
    final texts = <String>[];
    final media = <LegacyMedia>[];
    void read(Object? block) {
      if (block is String) {
        texts.add(files.restore(block));
        return;
      }
      final json = asJsonMap(block);
      if (json == null) return;
      switch (json['type']) {
        case 'text' || 'input_text' || 'output_text':
          if (json.str('text') case final text?) texts.add(files.restore(text));
        case 'image' || 'document' || 'audio' || 'file':
          media.addAll(_mediaOf(json, files) ?? const []);
        case 'image_url':
          final url =
              json.object('image_url')?.str('url') ??
              json.str('image_url') ??
              '';
          if (_dataUrl.firstMatch(url) case final match?) {
            media.add(
              LegacyMedia(
                data: files.textOf(url.substring(match.end)),
                mimeType: match[1]!,
                name: null,
              ),
            );
          } else if (url.isNotEmpty) {
            texts.add(url);
          }
        default:
          break;
      }
    }

    switch (content) {
      case final List<Object?> blocks:
        blocks.forEach(read);
      case final Map<Object?, Object?> block:
        read(block);
      case final String text:
        texts.add(files.restore(text));
      default:
        break;
    }
    return LegacyContent(
      texts.where((text) => text.isNotEmpty).join('\n\n'),
      media,
    );
  }

  /// Like [LegacyContent.of] for the result of a tool. Some tools of version 1
  /// answered with a picture written as JSON.
  factory LegacyContent.ofTool(Object? content, LiftedFiles files) {
    if (content is String && _pictureResult.hasMatch(content)) {
      final json = tryDecodeJsonObject(content);
      final picture = json == null ? null : _mediaOf(json, files);
      if (json != null && picture != null) {
        final note = json.str('note') ?? json.str('text') ?? '';
        return LegacyContent(files.restore(note), picture);
      }
    }
    return LegacyContent.of(content, files);
  }

  final String text;
  final List<LegacyMedia> media;

  static final RegExp _dataUrl = RegExp(
    r'^data:([\w.+-]+/[\w.+-]+)(?:;[\w=.+-]+)*;base64,',
  );
  static final RegExp _pictureResult = RegExp(r'^\s*\{\s*"type"\s*:\s*"image"');

  static List<LegacyMedia>? _mediaOf(JsonMap json, LiftedFiles files) {
    final source = json.object('source');
    final data = json.str('data') ?? source?.str('data');
    if (data == null) return null;
    final declared =
        json.text('mimeType') ??
        json.text('mime_type') ??
        source?.text('media_type');
    final format = json.text('format');
    return [
      LegacyMedia(
        data: files.textOf(data),
        mimeType:
            declared ??
            switch (json['type']) {
              'image' => 'image/jpeg',
              'audio' => 'audio/${_audioTypes[format] ?? format ?? 'mpeg'}',
              _ => 'application/octet-stream',
            },
        name:
            json.text('fileName') ?? json.text('filename') ?? json.text('name'),
      ),
    ];
  }

  static const Map<String, String> _audioTypes = {
    'mp3': 'mpeg',
    'm4a': 'mp4',
    'opus': 'ogg',
  };
}

/// The tool calls of an answer. Transcripts have them as `toolCalls`, the files
/// of the first versions as `tool_calls`.
List<ToolCallPart> toolCallsOf(
  JsonMap message,
  LiftedFiles files, {
  required String Function() newId,
}) => [
  for (final call in [
    ...message.objects('toolCalls'),
    ...message.objects('tool_calls'),
  ])
    if ((call.object('function') ?? call) case final function)
      if (function.text('name') case final name?)
        ToolCallPart(
          id: call.text('id') ?? newId(),
          name: name,
          argumentsJson: switch (function['arguments']) {
            final String text => files.restore(text),
            null => '{}',
            final arguments => files.restore(jsonEncode(arguments)),
          },
        ),
];
