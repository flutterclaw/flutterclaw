import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../../app/native/native_dialogs.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../button.dart';
import 'dialog_field.dart';
import 'dialog_place.dart';
import 'dialog_route.dart';

/// The basic dialog of Material 3.
class MaterialFcDialog extends StatelessWidget {
  const MaterialFcDialog(this.content, {super.key});

  final DialogContent content;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final isHuge = hasHugeText(context);
    return DialogPlace(
      width: 560,
      narrowest: 280,
      margin: EdgeInsets.symmetric(
        horizontal: isHuge ? FcSpace.x4 : FcSpace.x8,
        vertical: FcSpace.x6,
      ),
      label: content.title,
      child: Material(
        color: fc.colors.raised,
        shape: fc.shape.rounded(
          fc.shape.sheet,
          side: fc.colors.highContrast
              ? BorderSide(color: fc.colors.outline)
              : BorderSide.none,
        ),
        child: DialogAnswers(
          content: content,
          builder: (context, field, choose) => Padding(
            padding: EdgeInsets.all(isHuge ? FcSpace.x4 : FcSpace.x6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: FcSpace.x4,
                      children: [
                        WholeWords(content.title, style: fc.type.heading),
                        if (content.message case final message?)
                          WholeWords(
                            message,
                            style: fc.type.callout.copyWith(
                              color: fc.colors.textSecondary,
                            ),
                          ),
                        ?field,
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: FcSpace.x4),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  // On top of each other, the way out is the last one.
                  overflowDirection: VerticalDirection.up,
                  spacing: FcSpace.x2,
                  children: [
                    for (final (i, button) in content.buttons.indexed)
                      FcButton(
                        label: button.label,
                        kind: FcButtonKind.plain,
                        destructive:
                            button.role == FcNativeButtonRole.destructive,
                        onPressed: choose(i),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
