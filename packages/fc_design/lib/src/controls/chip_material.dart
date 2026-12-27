import 'package:material_ui/material_ui.dart';

import '../app/strings.dart';
import '../foundation/icons.dart';
import '../foundation/theme.dart';
import 'chip.dart';

/// The chips of `material_ui`: one that can be chosen, or one that holds data.
class MaterialFcChip extends StatelessWidget {
  const MaterialFcChip(this.chip, {super.key});

  final FcChip chip;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final scheme = Theme.of(context).colorScheme;
    final FcChip(:onTap, :onRemove, :icon, :leading, :selected) = chip;
    final tone = chip.tone == null ? null : fc.colors.tone(chip.tone!);
    final ink = selected
        ? fc.colors.onAccentContainer
        : tone?.onContainer ?? scheme.onSurfaceVariant;
    // A chip without a callback is drawn as disabled, which a label is not.
    final still = onTap == null && onRemove == null;
    final chipWidget = InputChip(
      label: Text(chip.label),
      labelStyle: fc.type.button.copyWith(color: ink),
      avatar:
          leading ??
          (icon == null
              ? null
              : FcIconView(
                  icon,
                  size: 18,
                  color: selected || tone != null ? ink : fc.colors.accent,
                )),
      selected: selected,
      showCheckmark: icon == null && leading == null,
      checkmarkColor: ink,
      backgroundColor: tone?.container,
      selectedColor: fc.colors.accentContainer,
      side: selected || tone != null
          ? BorderSide.none
          : BorderSide(color: scheme.outlineVariant),
      onPressed: still ? () {} : onTap,
      onDeleted: onRemove,
      deleteIcon: Icon(
        Icons.close,
        size: 18,
        semanticLabel: '${context.strings.remove}, ${chip.label}',
      ),
      deleteIconColor: ink,
      deleteButtonTooltipMessage: context.strings.remove,
    );
    // Chips also stand on a page, where nothing else would show their ink.
    return Material(
      type: MaterialType.transparency,
      child: still
          ? Semantics(
              label: chip.label,
              container: true,
              excludeSemantics: true,
              child: ExcludeFocus(child: IgnorePointer(child: chipWidget)),
            )
          : chipWidget,
    );
  }
}
