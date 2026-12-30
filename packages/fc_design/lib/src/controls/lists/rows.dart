import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../button.dart';
import '../fields/code_field.dart';
import '../fields/field_core.dart';
import '../fields/text_field_apple.dart';
import '../fields/text_field_material.dart';
import '../haptics.dart';
import '../toggles.dart';
import '../toggles_apple.dart';
import '../toggles_material.dart';
import 'row_tile.dart';

/// A setting that is on or off. The whole row is the target.
class FcSwitchRow extends StatelessWidget {
  const FcSwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.subtitleTone,
    this.leading,
    this.icon,
    this.iconTone,
    this.busy = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final FcTone? subtitleTone;
  final Widget? leading;
  final FcIcon? icon;
  final FcTone? iconTone;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  /// The change is on its way and cannot be changed again yet.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final toggle = onChanged == null || busy
        ? null
        : () {
            FcHaptics.toggled();
            onChanged(!value);
          };
    return RowTile(
      title: title,
      subtitle: subtitle,
      subtitleTone: subtitleTone,
      leading: leading,
      icon: icon,
      iconTone: iconTone,
      enabled: onChanged != null,
      onTap: toggle,
      role: RowRole(toggled: value),
      // The row speaks for the switch and takes the focus.
      trailing: ExcludeFocus(
        child: ExcludeSemantics(
          child: FcSwitch(value: value, onChanged: busy ? null : onChanged),
        ),
      ),
    );
  }
}

/// A row that can be chosen: one of a group, or any number of them.
class FcCheckRow extends StatelessWidget {
  /// One of a group. The others are not chosen.
  const FcCheckRow.single({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.subtitleTone,
    this.leading,
    this.icon,
    this.iconTone,
    this.detail,
    this.semanticLabel,
    super.key,
  }) : multiple = false;

  /// Any number of a group.
  const FcCheckRow.multiple({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.subtitleTone,
    this.leading,
    this.icon,
    this.iconTone,
    this.detail,
    this.semanticLabel,
    super.key,
  }) : multiple = true;

  final String title;
  final String? subtitle;
  final FcTone? subtitleTone;
  final Widget? leading;
  final FcIcon? icon;
  final FcTone? iconTone;

  /// Leads to more about the row without choosing it. Reachable on its own.
  final FcIconButton? detail;

  /// In place of the texts, for screen readers.
  final String? semanticLabel;
  final bool selected;

  /// Null disables the row.
  final VoidCallback? onTap;

  final bool multiple;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    final apple = context.fc.isApple;
    final mark = apple
        ? _AppleMark(selected: selected, multiple: multiple)
        : MaterialMark(
            selected: selected,
            multiple: multiple,
            enabled: onTap != null,
          );
    // Material puts the control in front of the text, unless something else is
    // there.
    final leads = !apple && leading == null && icon == null;
    return RowTile(
      title: title,
      subtitle: subtitle,
      subtitleTone: subtitleTone,
      leading: leads ? mark : leading,
      icon: icon,
      iconTone: iconTone,
      // An empty circle next to a button would leave little room for the text.
      trailing: switch ((
        leads || (detail != null && !selected) ? null : mark,
        detail,
      )) {
        (final mark?, final detail?) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [mark, detail],
        ),
        (final mark, final detail) => mark ?? detail,
      },
      // Its sign is in the middle of a target that is far larger.
      trailingOverhang: detail == null ? 0 : FcSpace.x3,
      semanticLabel: semanticLabel,
      enabled: onTap != null,
      selected: !apple && selected,
      role: RowRole(checked: selected, exclusive: multiple ? null : true),
      onTap: onTap == null
          ? null
          : () {
              FcHaptics.selection();
              onTap();
            },
    );
  }
}

class _AppleMark extends StatelessWidget {
  const _AppleMark({required this.selected, required this.multiple});

  final bool selected;
  final bool multiple;

  @override
  Widget build(BuildContext context) => multiple
      ? CheckCircle(value: selected)
      // Keeps its place, so that no text moves when the choice does.
      : SizedBox.square(
          dimension: symbolSize(context, 20),
          child: selected
              ? FcIconView(
                  FcIcon.check,
                  size: symbolSize(context, 20),
                  color: context.colors.accent,
                )
              : null,
        );
}

/// A name and a field for its value in one row, for forms.
class FcFieldRow extends StatelessWidget {
  const FcFieldRow({
    required this.label,
    this.controller,
    this.hint,
    this.error,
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
    this.trailing,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    this.isValue = false,
    this.hintCounts = false,
    super.key,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;

  /// Whether an empty field stands for what the [hint] says. Then it is always
  /// seen, also on Android, where the label otherwise covers it.
  final bool hintCounts;

  /// Shown below the field and announced when it appears.
  final String? error;

  final bool secret;
  final int lines;
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final bool autocorrect;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;

  /// Offers to paste while the field is empty.
  final bool pasteButton;

  /// Something to do with the whole row, such as taking it away.
  final FcIconButton? trailing;

  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;

  /// Something short, such as a number, among rows with values. On iOS it stands
  /// at the end of its row like those.
  final bool isValue;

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
    trailing: trailing,
    isOneLine: secret || (maxLines ?? lines) == 1,
    onChanged: onChanged,
    formatters: inputFormatters,
    builder: (context, parts) => context.fc.isApple
        ? AppleFieldRow(this, parts)
        : MaterialFieldRow(this, parts),
  );
}

/// An action as the last row of a group, or in a group of its own.
class FcButtonRow extends StatelessWidget {
  const FcButtonRow({
    required this.label,
    required this.onPressed,
    this.subtitle,
    this.subtitleTone,
    this.icon,
    this.destructive = false,
    this.busy = false,
    super.key,
  });

  final String label;

  /// What came of it, for one that stays where it is.
  final String? subtitle;
  final FcTone? subtitleTone;

  /// Null disables the row.
  final VoidCallback? onPressed;

  final FcIcon? icon;
  final bool destructive;
  final bool busy;

  @override
  Widget build(BuildContext context) => RowTile(
    title: label,
    subtitle: subtitle,
    subtitleTone: subtitleTone,
    icon: icon,
    accent: true,
    destructive: destructive,
    busy: busy,
    enabled: onPressed != null,
    onTap: onPressed,
  );
}
