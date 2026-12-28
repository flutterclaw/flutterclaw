import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../focus_mark.dart';
import 'menu_panel.dart';

/// The menu of Material 3 Expressive: one surface for each section, with a small
/// gap between them.
class MaterialFcMenu extends StatelessWidget {
  const MaterialFcMenu({required this.sections, required this.back, super.key});

  final List<List<MenuEntry>> sections;
  final MenuEntry? back;

  static const _outer = Radius.circular(16);
  static const _inner = Radius.circular(8);

  /// Lighter than what it opens over, which is often the composer. A shadow does
  /// that in the light, and does not show on a dark page.
  static Color groundOver(BuildContext context) => context.colors.isDark
      ? context.colors.lifted.raised
      : Theme.of(context).colorScheme.surfaceContainerLow;

  @override
  Widget build(BuildContext context) {
    final all = [for (final section in sections) ...section];
    // In the largest letters a word needs the place of its symbol as well.
    final icons =
        !hasHugeText(context) &&
        all.any((entry) => entry.action.icon != null || entry.action.selected);
    final groups = [
      if (back case final back?) [_MaterialBack(back)],
      for (final section in sections)
        [for (final entry in section) _MaterialEntry(entry, icons: icons)],
    ];
    final ground = groundOver(context);
    return IntrinsicWidth(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: 176,
          maxWidth: MediaQuery.textScalerOf(context).scale(300),
        ),
        child: SingleChildScrollView(
          primary: false,
          clipBehavior: Clip.none,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              for (final (i, group) in groups.indexed)
                Material(
                  color: ground,
                  elevation: 3,
                  shadowColor: context.colors.shadow,
                  borderRadius: BorderRadius.vertical(
                    top: i == 0 ? _outer : _inner,
                    bottom: i == groups.length - 1 ? _outer : _inner,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(FcSpace.x1),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: group,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MaterialRow extends StatelessWidget {
  const _MaterialRow({
    required this.entry,
    required this.children,
    this.selected = false,
  });

  final MenuEntry entry;
  final bool selected;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(selected ? 12 : 8);
    return FocusMark(
      gap: MaterialOutline.inside,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: selected ? context.colors.accentContainer : null,
        ),
        child: InkWell(
          onTap: entry.onTap,
          focusNode: entry.focus,
          borderRadius: radius,
          excludeFromSemantics: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FcSpace.x3,
                vertical: FcSpace.x2,
              ),
              child: Row(spacing: FcSpace.x3, children: children),
            ),
          ),
        ),
      ),
    );
  }
}

class _MaterialBack extends StatelessWidget {
  const _MaterialBack(this.entry);

  final MenuEntry entry;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Semantics(
      container: true,
      button: true,
      label: entry.action.label,
      hint: context.strings.back,
      onTap: entry.onTap,
      excludeSemantics: true,
      child: _MaterialRow(
        entry: entry,
        children: [
          FcIconView(
            FcIcon.back,
            size: symbolSize(context, 20),
            color: fc.colors.textSecondary,
          ),
          Expanded(
            child: WholeWords(
              entry.action.label,
              style: fc.type.button.copyWith(color: fc.colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _MaterialEntry extends StatelessWidget {
  const _MaterialEntry(this.entry, {required this.icons});

  final MenuEntry entry;
  final bool icons;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final action = entry.action;
    final ink = !action.enabled
        ? fc.colors.textTertiary
        : action.selected
        ? fc.colors.onAccentContainer
        : action.destructive
        ? fc.colors.tone(FcTone.danger).ink
        : fc.colors.text;
    final quiet = action.enabled && !action.selected && !action.destructive
        ? fc.colors.textSecondary
        : ink;
    return Semantics(
      container: true,
      button: true,
      enabled: action.enabled,
      selected: action.selected ? true : null,
      label: action.label,
      value: action.subtitle,
      onTap: entry.onTap,
      excludeSemantics: true,
      child: _MaterialRow(
        entry: entry,
        selected: action.selected,
        children: [
          if (icons)
            SizedBox.square(
              dimension: symbolSize(context, 20),
              child: action.icon != null
                  ? FcIconView(
                      action.icon!,
                      size: symbolSize(context, 20),
                      color: quiet,
                    )
                  : action.selected
                  ? FcIconView(
                      FcIcon.check,
                      size: symbolSize(context, 20),
                      color: ink,
                    )
                  : null,
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                WholeWords(
                  action.label,
                  style: fc.type.body.copyWith(color: ink),
                ),
                if (action.subtitle case final subtitle?)
                  WholeWords(
                    subtitle,
                    style: fc.type.footnote.copyWith(color: quiet),
                  ),
              ],
            ),
          ),
          if (action.children.isNotEmpty)
            FcIconView(FcIcon.next, size: symbolSize(context, 18), color: quiet)
          else if (action.selected && (action.icon != null || !icons))
            FcIconView(FcIcon.check, size: symbolSize(context, 18), color: ink),
        ],
      ),
    );
  }
}
