import 'package:flutter/foundation.dart';

/// One question of an agent.
@immutable
final class FcQuestion {
  const FcQuestion({
    required this.id,
    required this.text,
    this.options = const [],
    this.multiple = false,
    this.allowsOther = true,
    this.secret = false,
    this.hint,
  });

  final String id;
  final String text;

  /// Empty for a question that is answered with text.
  final List<FcQuestionOption> options;

  /// Several options can be true.
  final bool multiple;

  /// Offers a field for an answer that is not among [options].
  final bool allowsOther;

  /// The answer is a password or a key: it is hidden while it is typed and never
  /// shown afterwards.
  final bool secret;

  /// An example, shown in the empty field.
  final String? hint;

  /// A tap on an option says everything there is to say.
  bool get isOneTap => options.isNotEmpty && !multiple;
}

@immutable
final class FcQuestionOption {
  const FcQuestionOption({required this.id, required this.label, this.detail});

  final String id;
  final String label;

  /// What choosing it means.
  final String? detail;
}

/// What the user answered to one question.
@immutable
final class FcAnswer {
  const FcAnswer({this.options = const {}, this.text});

  /// The ids of the chosen options.
  final Set<String> options;

  /// Typed by the user, unchanged, also when it begins or ends with a space.
  final String? text;

  bool get isEmpty => options.isEmpty && (text ?? '').trim().isEmpty;

  @override
  bool operator ==(Object other) =>
      other is FcAnswer &&
      other.text == text &&
      setEquals(other.options, options);

  @override
  int get hashCode => Object.hash(text, Object.hashAllUnordered(options));

  /// Without the text, which may be a secret.
  @override
  String toString() => 'FcAnswer($options, ${text?.length ?? 0} characters)';
}
