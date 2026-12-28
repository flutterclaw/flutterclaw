import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputDecoration, Material, MaterialType, TextField;

import '../../foundation/direction.dart';
import '../../foundation/large_text.dart';
import '../../foundation/theme.dart';
import 'field.dart';

class MaterialComposerField extends StatelessWidget {
  const MaterialComposerField(this.field, {super.key});

  final ComposerField field;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Material(
      type: MaterialType.transparency,
      child: TypedDirection(
        text: field.controller.text,
        builder: (context, direction) => TextField(
          textDirection: direction,
          controller: field.controller.text,
          focusNode: field.controller.focusNode,
          decoration:
              InputDecoration.collapsed(
                hintText: field.hint,
                hintStyle: fc.type.body.copyWith(
                  color: fc.colors.textSecondary,
                ),
              ).copyWith(
                hintMaxLines: hasLargeText(context) ? 3 : 1,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
          style: fc.type.body.copyWith(color: fc.colors.text),
          cursorColor: AgentTint.of(context).solid,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          textCapitalization: TextCapitalization.sentences,
          minLines: ComposerField.minLines,
          maxLines: ComposerField.maxLines,
          inputFormatters: field.formatters,
          autofocus: field.autofocus,
          contentInsertionConfiguration: field.insertion,
          contextMenuBuilder: field.menu,
        ),
      ),
    );
  }
}
