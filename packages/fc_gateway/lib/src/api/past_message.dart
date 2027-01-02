import 'package:fc_core/fc_core.dart';

import 'content_input.dart';

/// An earlier message a client sends along.
final class PastMessage {
  /// A picture inside the text of an answer is a great many letters that say
  /// nothing to a model, and a client sends them back with each request.
  PastMessage(this.role, String text, {this.images = const []})
    : text = role == 'user' ? text : text.replaceAll(_inText, picture);

  final String role;
  final String text;
  final List<InlineImage> images;

  bool get isUser => role == 'user';

  /// Stands in the text for each picture that did not come along, so that the
  /// agent does not speak of it as if nobody had sent one.
  static const String picture = '[picture]';

  static final RegExp _inText = RegExp(
    r'!\[[^\[\]]*\]\(data:[^()]*\)',
    caseSensitive: false,
  );

  /// [text] with a line for each of [count] pictures that are missing.
  String textWithout(int count) => [
    if (text.trim().isNotEmpty) text,
    for (var i = 0; i < count; i++) picture,
  ].join('\n');

  /// [text] as the user wrote it, whether or not it has such lines.
  static String asked(String text) => text
      .split('\n')
      .where((line) => line.trim() != picture)
      .join('\n')
      .trim();
}

/// The messages of the user and the assistant in [messages].
List<PastMessage> pastMessages(Object? messages) => [
  if (messages is List)
    for (final (index, message) in messages.indexed)
      if (asJsonMap(message) case final map?
          when map['role'] == 'user' || map['role'] == 'assistant')
        _pastMessage(map, index),
];

PastMessage _pastMessage(JsonMap message, int index) {
  final content = ContentInput.parse(
    message['content'],
    param: 'messages[$index].content',
  );
  return PastMessage(
    message['role']! as String,
    content.text,
    images: content.images,
  );
}
