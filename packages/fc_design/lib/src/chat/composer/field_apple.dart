import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTextField;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controls/one_line.dart';
import '../../foundation/direction.dart';
import '../../foundation/theme.dart';
import 'field.dart';

class AppleComposerField extends StatelessWidget {
  const AppleComposerField(this.parts, {super.key});

  final ComposerField parts;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final text = parts.controller.text;
    final style = DefaultTextStyle.of(context).style.merge(fc.type.body);
    const padding = EdgeInsets.symmetric(vertical: 11);
    // The placeholder of the library breaks into lines that the field has no room
    // for.
    final hint = ExcludeSemantics(
      child: Padding(
        // Large text fills the line up to the round button.
        padding: padding.add(const EdgeInsetsDirectional.only(end: 4)),
        child: FcOneLine(
          parts.hint,
          style: style.copyWith(color: fc.colors.textSecondary),
        ),
      ),
    );
    return Semantics(
      // iOS reads a hint late or, if the user has turned them off, never.
      label: parts.hint,
      child: Stack(
        children: [
          Positioned.fill(
            child: ListenableBuilder(
              listenable: text,
              builder: (context, child) =>
                  text.text.isEmpty ? child! : const SizedBox.shrink(),
              child: hint,
            ),
          ),
          TypedDirection(
            text: text,
            builder: (context, direction) => CupertinoTextField(
              textDirection: direction,
              controller: text,
              focusNode: parts.controller.focusNode,
              decoration: null,
              padding: padding,
              style: style.copyWith(color: fc.colors.text),
              cursorColor: AgentTint.of(context).solid,
              keyboardAppearance: fc.colors.brightness,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              textCapitalization: TextCapitalization.sentences,
              minLines: ComposerField.minLines,
              maxLines: ComposerField.maxLines,
              inputFormatters: parts.formatters,
              autofocus: parts.autofocus,
              contentInsertionConfiguration: parts.insertion,
              contextMenuBuilder: parts.menu,
            ),
          ),
        ],
      ),
    );
  }
}
