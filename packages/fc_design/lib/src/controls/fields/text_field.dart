import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/theme.dart';
import 'code_field.dart';
import 'field_core.dart';
import 'text_field_apple.dart';
import 'text_field_material.dart';

/// One line or several lines of text.
class FcTextField extends StatelessWidget {
  const FcTextField({
    this.controller,
    this.label,
    this.hint,
    this.help,
    this.error,
    this.icon,
    this.secret = false,
    this.lines = 1,
    this.maxLines,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.autocorrect = true,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.pasteButton = false,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    super.key,
  });

  /// Created and disposed by the field if null.
  final TextEditingController? controller;

  /// What belongs into the field. Stays visible while typing.
  final String? label;

  /// An example, shown while the field is empty.
  final String? hint;

  /// Supporting text below the field.
  final String? help;

  /// Replaces [help] and is announced when it appears.
  final String? error;

  final FcIcon? icon;

  /// A key or a password: hidden, with a button that shows it, not learned by the
  /// keyboard and never corrected.
  final bool secret;

  /// Height at the start.
  final int lines;

  /// How far it grows before it scrolls. Defaults to [lines].
  final int? maxLines;

  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;

  /// Off for addresses, keys and names of things.
  final bool autocorrect;

  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;

  /// Offers to paste while the field is empty.
  final bool pasteButton;

  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;

  /// See [holdsCode].
  bool get isCode => holdsCode(
    secret: secret,
    autocorrect: autocorrect,
    keyboardType: keyboardType,
  );

  @override
  Widget build(BuildContext context) => FieldCore(
    controller: controller,
    focusNode: focusNode,
    secret: secret,
    enabled: enabled,
    pasteButton: pasteButton,
    isOneLine: secret || (maxLines ?? lines) == 1,
    onChanged: onChanged,
    formatters: inputFormatters,
    builder: (context, parts) => context.fc.isApple
        ? AppleTextField(this, parts)
        : MaterialFcTextField(this, parts),
  );
}

/// Search inside of content. The search of a page belongs into `FcPage.search`.
class FcSearchField extends StatelessWidget {
  const FcSearchField({
    required this.hint,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });

  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => FieldCore(
    controller: controller,
    focusNode: focusNode,
    clearButton: true,
    onChanged: onChanged,
    builder: (context, parts) => context.fc.isApple
        ? AppleSearchField(this, parts)
        : MaterialFcSearchField(this, parts),
  );
}
