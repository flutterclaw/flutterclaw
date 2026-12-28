import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controls/fields/resting_cursor.dart';
import '../../foundation/theme.dart';
import 'controller.dart';
import 'field_apple.dart';
import 'field_material.dart';

/// The text of the composer: one to six lines, then it scrolls.
class ComposerField extends StatelessWidget {
  const ComposerField({
    required this.controller,
    required this.hint,
    required this.formatters,
    required this.menu,
    this.autofocus = false,
    this.insertion,
    super.key,
  });

  final FcComposerController controller;
  final String hint;
  final List<TextInputFormatter> formatters;

  /// Has to stay the same function, or an open menu opens again.
  final EditableTextContextMenuBuilder menu;
  final bool autofocus;
  final ContentInsertionConfiguration? insertion;

  static const minLines = 1;
  static const maxLines = 6;

  /// How high it is with one line of text, with the space above and below it.
  static double lineHeight(BuildContext context) {
    final fc = context.fc;
    final body = fc.type.body;
    final line =
        MediaQuery.textScalerOf(context).scale(body.fontSize!) * body.height!;
    return line + 2 * (fc.isApple ? 11 : 12);
  }

  @override
  Widget build(BuildContext context) => RestingCursor(
    controller: controller.text,
    focusNode: controller.focusNode,
    child: context.fc.isApple
        ? AppleComposerField(this)
        : MaterialComposerField(this),
  );
}

/// Hands a long paste to [take], which may turn it into a file. What it does not
/// take is written.
class LongPaste extends TextInputFormatter {
  LongPaste(this.take);

  final bool Function(String text) take;

  /// More than this would push the chat out of the screen.
  static const _characters = 2000;
  static const _lines = 40;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final selected = oldValue.selection.isValid
        ? oldValue.selection
        : TextSelection.collapsed(offset: oldValue.text.length);
    final rest = oldValue.text.length - (selected.end - selected.start);
    final length = newValue.text.length - rest;
    if (length < _lines) return newValue;
    final end = selected.start + length;
    if (end > newValue.text.length) return newValue;
    final added = newValue.text.substring(selected.start, end);
    final isLong =
        length > _characters || '\n'.allMatches(added).length > _lines;
    if (!isLong || !take(added)) return newValue;
    return TextEditingValue(
      text:
          selected.textBefore(oldValue.text) +
          selected.textAfter(oldValue.text),
      selection: TextSelection.collapsed(offset: selected.start),
    );
  }
}

/// Asks whether there is something else to paste before the field pastes text.
class PasteFirst extends Action<PasteTextIntent> {
  PasteFirst(this.paste);

  final void Function(VoidCallback asText) paste;

  @override
  void invoke(PasteTextIntent intent) {
    // What the field itself does. It is gone once this has returned.
    final field = callingAction;
    paste(() => field?.invoke(intent));
  }
}
