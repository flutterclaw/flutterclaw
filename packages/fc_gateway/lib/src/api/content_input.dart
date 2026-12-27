import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_error.dart';

/// What a client wrote in one message: text, and the images that came with it.
final class ContentInput {
  const ContentInput(this.text, [this.images = const []]);

  /// Reads the `content` of a message: a string, or a list of parts in the
  /// format of OpenAI. [param] names the field in a refusal.
  factory ContentInput.parse(Object? content, {required String param}) {
    if (content == null) return const ContentInput('');
    if (content is String) return ContentInput(content);
    if (content is num || content is bool) return ContentInput('$content');
    if (content is! List) {
      throw _refused(
        'Unsupported message content',
        'invalid_content_part',
        param,
      );
    }
    final texts = <String>[];
    final images = <({String mimeType, Uint8List bytes})>[];
    for (final part in content) {
      if (part is String) {
        texts.add(part);
        continue;
      }
      final map = asJsonMap(part);
      if (map == null) {
        throw _refused(
          'Content parts must be objects',
          'invalid_content_part',
          param,
        );
      }
      switch (map['type']) {
        case 'text' || 'input_text' || 'output_text':
          texts.add('${map['text'] ?? ''}');
        case 'image_url' || 'input_image':
          if (images.length >= maxImages) {
            throw _refused(
              'At most $maxImages images in one message',
              'invalid_content_part',
              param,
            );
          }
          images.add(_image(map['image_url'], param));
        case 'file' || 'input_file':
          throw _refused(
            'Inline image inputs are supported, but uploaded files and '
                'document inputs are not supported on this endpoint.',
            'unsupported_content_type',
            param,
          );
        case final type:
          throw _refused(
            "Unsupported content part type '$type'. Only text and "
                'image_url/input_image parts are supported.',
            'unsupported_content_type',
            param,
          );
      }
    }
    return ContentInput(texts.join('\n'), images);
  }

  static const int maxImages = 20;

  final String text;
  final List<({String mimeType, Uint8List bytes})> images;

  /// Whether there is nothing to answer.
  bool get isEmpty => text.trim().isEmpty && images.isEmpty;

  /// Puts the images into the media store of the runtime.
  Future<List<Attachment>> attach(MediaService media) async => [
    for (final (index, image) in images.indexed)
      await media.import(
        Stream.value(image.bytes),
        name: 'image-${index + 1}.${image.mimeType.split('/').last}',
        mimeType: image.mimeType,
      ),
  ];

  static ({String mimeType, Uint8List bytes}) _image(
    Object? value,
    String param,
  ) {
    final url = value is String ? value : asJsonMap(value)?.str('url');
    final match = url == null
        ? null
        : RegExp(r'^data:(image/[a-zA-Z0-9.+-]{1,40});base64,').firstMatch(url);
    if (url != null && match != null) {
      try {
        final bytes = base64.decode(url.substring(match.end).trim());
        if (bytes.isNotEmpty) {
          return (mimeType: match[1]!.toLowerCase(), bytes: bytes);
        }
      } on FormatException {
        // Refused below.
      }
    }
    // Fetching an address a client names would let it reach, through the phone,
    // what it cannot reach by itself.
    throw _refused(
      'This phone accepts images as data:image/... URLs only',
      'invalid_image_url',
      param,
    );
  }

  static ApiError _refused(String message, String code, String param) =>
      ApiError(400, message, code: code, param: param);
}

/// An earlier message a client sends along.
typedef PastMessage = ({String role, String text});

/// The messages of the user and the assistant in [messages], as text.
List<PastMessage> pastMessages(Object? messages) => [
  if (messages is List)
    for (final (index, message) in messages.indexed)
      if (asJsonMap(message) case final map?
          when map['role'] == 'user' || map['role'] == 'assistant')
        (
          role: map['role']! as String,
          text: ContentInput.parse(
            map['content'],
            param: 'messages[$index].content',
          ).text,
        ),
];
