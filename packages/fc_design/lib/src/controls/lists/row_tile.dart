import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../../app/layout.dart';
import '../../app/strings.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../action.dart';
import '../feedback/spinner.dart';
import '../feedback/tone_icon.dart';
import '../ground.dart';
import '../overlays/menu_region.dart';
import 'row_arrow.dart';
import 'row_layout.dart';
import 'row_scope.dart';
import 'row_surface.dart';

/// What screen readers say about a row besides its texts.
@immutable
final class RowRole {
  const RowRole({this.toggled, this.checked, this.exclusive});

  /// A switch, on or off.
  final bool? toggled;

  /// A box that is checked or not, or one option of a group.
  final bool? checked;

  /// Whether choosing this one ends the choice of another.
  final bool? exclusive;
}

/// Which of its containers Android puts below the icon of a row. A list whose
/// groups differ in it is a list of places, and not of one more line each.
enum FcTileRole { accent, second, third, plain }

/// The one implementation of every row of text. `FcRow` and its relatives decide
/// what stands at its ends and what a tap means.
class RowTile extends StatelessWidget {
  const RowTile({
    required this.title,
    this.subtitle,
    this.subtitleTone,
    this.leading,
    this.icon,
    this.iconTone,
    this.iconTile = false,
    this.tileRole = FcTileRole.accent,
    this.value,
    this.trailing,
    this.trailingOverhang = 0,
    this.onTap,
    this.disclosure = false,
    this.selected = false,
    this.destructive = false,
    this.busy = false,
    this.enabled = true,
    this.accent = false,
    this.menu = const [],
    this.maxTitleLines,
    this.maxSubtitleLines,
    this.semanticLabel,
    this.role = const RowRole(),
    super.key,
  });

  final String title;
  final String? subtitle;
  final FcTone? subtitleTone;
  final Widget? leading;
  final FcIcon? icon;
  final FcTone? iconTone;
  final bool iconTile;
  final FcTileRole tileRole;
  final String? value;
  final Widget? trailing;

  /// See [RowLayout.trailingOverhang].
  final double trailingOverhang;
  final VoidCallback? onTap;
  final bool disclosure;
  final bool selected;
  final bool destructive;
  final bool busy;
  final bool enabled;

  /// The title is a button.
  final bool accent;

  final List<FcAction> menu;
  final int? maxTitleLines;
  final int? maxSubtitleLines;
  final String? semanticLabel;
  final RowRole role;

  @override
  Widget build(BuildContext context) {
    final swipe = RowScope.of(context)?.swipe ?? const <FcAction>[];
    // Whoever cannot swipe finds the same actions in the menu.
    final menu = this.menu.isEmpty ? swipe : this.menu;
    if (menu.isEmpty || !enabled) return _row(context, null, swipe);
    return MenuRegion(
      actions: menu,
      radius: context.fc.shape.group,
      builder: (context, open) => _row(context, open, swipe),
    );
  }

  Widget _row(
    BuildContext context,
    VoidCallback? openMenu,
    List<FcAction> swipe,
  ) {
    final fc = context.fc;
    final colors = fc.colors;
    final onTap = enabled && !busy ? this.onTap : null;
    final interactive = this.onTap != null || role.toggled != null;
    final danger = colors.tone(FcTone.danger);

    final selectedInk = colors.onAccentContainer;
    final ink = switch (null) {
      _ when !enabled => colors.textTertiary,
      _ when destructive => danger.ink,
      _ when selected => selectedInk,
      _ when accent => colors.accent,
      _ => colors.text,
    };
    final quiet = switch (null) {
      _ when !enabled => colors.textTertiary,
      _ when selected => selectedInk.withValues(alpha: 0.8),
      _ => colors.textSecondary,
    };

    final titleLines = _lines(context, maxTitleLines);
    var title = CutLine.of(
      NaturalText.label(
        this.title,
        maxLines: titleLines,
        style: fc.type.body.copyWith(color: ink),
      ),
      lines: titleLines,
    );
    final subtitleLines = _lines(context, maxSubtitleLines);
    var subtitle = switch (this.subtitle) {
      final text? => CutLine.of(
        ToneText(
          text,
          tone: enabled ? subtitleTone : null,
          maxLines: subtitleLines,
          style: fc.type.callout.copyWith(color: quiet),
        ),
        lines: subtitleLines,
      ),
      null => null,
    };
    Widget? value = switch (this.value) {
      final text? => NaturalText.label(
        text,
        style: (fc.isApple ? fc.type.body : fc.type.callout).copyWith(
          color: quiet,
        ),
      ),
      null => null,
    };
    var leading = _leading(context, ink: ink, quiet: quiet);
    if (semanticLabel != null) {
      title = ExcludeSemantics(child: title);
      subtitle = subtitle == null ? null : ExcludeSemantics(child: subtitle);
      value = value == null ? null : ExcludeSemantics(child: value);
      leading = leading == null ? null : ExcludeSemantics(child: leading);
    }

    return Semantics(
      container: true,
      button: interactive && role.toggled == null && role.checked == null
          ? true
          : null,
      toggled: role.toggled,
      checked: role.checked,
      inMutuallyExclusiveGroup: role.exclusive,
      selected: selected && role.checked == null ? true : null,
      enabled: interactive ? enabled && !busy : null,
      label: semanticLabel,
      value: busy ? context.strings.busy : null,
      onTap: onTap,
      onLongPress: openMenu,
      customSemanticsActions: swipe.isEmpty || !enabled
          ? null
          : {
              for (final action in swipe)
                CustomSemanticsAction(label: action.label): ?action.onSelected,
            },
      child: RowSurface(
        onTap: onTap,
        selected: selected,
        builder: (context, separator) => RowLayout(
          metrics: fc.isApple
              ? RowMetrics.iosOf(context)
              : subtitle == null
              ? RowMetrics.material
              : const RowMetrics.twoLines(),
          separator: separator,
          leading: leading,
          title: title,
          value: value,
          subtitle: subtitle,
          trailing: _trailing(context),
          trailingOverhang: trailingOverhang,
        ),
      ),
    );
  }

  static int? _lines(BuildContext context, int? most) =>
      most == null ? null : linesFor(context, most);

  Widget? _leading(
    BuildContext context, {
    required Color ink,
    required Color quiet,
  }) {
    if (leading case final leading?) {
      return enabled ? leading : Opacity(opacity: 0.5, child: leading);
    }
    final icon = this.icon;
    if (icon == null) return null;
    final fc = context.fc;
    // Symbols grow with the text, but less.
    final scale =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5).scale(100) /
        100;
    if (iconTone case final iconTone? when enabled) {
      final tone = fc.colors.tone(iconTone);
      return IconTile(
        icon: icon,
        color: tone.container,
        ink: tone.ink,
        scale: scale,
      );
    }
    if (iconTile && enabled) {
      final (color, ink) = _tileColors(context);
      return IconTile(icon: icon, color: color, ink: ink, scale: scale);
    }
    return FcIconView(
      icon,
      size: (fc.isApple ? 22 : 24) * scale,
      fill: selected ? 1 : 0,
      color: enabled && !destructive && !selected
          ? (fc.isApple || accent ? fc.colors.accent : quiet)
          : ink,
    );
  }

  (Color, Color) _tileColors(BuildContext context) {
    final fc = context.fc;
    if (fc.isApple) {
      final tone = fc.colors.tone(FcTone.neutral);
      return (tone.container, tone.ink);
    }
    // The row itself has the color of the container then.
    if (selected) return (fc.colors.accent, fc.colors.onAccent);
    final scheme = Theme.of(context).colorScheme;
    return switch (tileRole) {
      FcTileRole.accent => (
        fc.colors.accentContainer,
        fc.colors.onAccentContainer,
      ),
      FcTileRole.second => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      FcTileRole.third => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      FcTileRole.plain => (
        fc.colors.onCard(context.pageBelow).fill,
        fc.colors.textSecondary,
      ),
    };
  }

  Widget? _trailing(BuildContext context) {
    final fc = context.fc;
    final parts = [
      if (busy) FcSpinner(color: fc.colors.textSecondary) else ?trailing,
      // Beside its page a list of the iPad has none, as in the apps of the system:
      // the chosen row says what is open.
      if (disclosure && !(fc.isApple && isListOfPanes(context)))
        const FcRowArrow(),
    ];
    return switch (parts) {
      [] => null,
      [final only] => only,
      _ => Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: parts),
    };
  }
}

/// A symbol on a small tinted shape: a rounded square on iOS, a circle on Android.
class IconTile extends StatelessWidget {
  const IconTile({
    required this.icon,
    required this.color,
    required this.ink,
    this.scale = 1,
    super.key,
  });

  final FcIcon icon;
  final Color color;
  final Color ink;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return SizedBox.square(
      dimension: (fc.isApple ? 30 : 40) * scale,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: color,
          shape: fc.isApple
              ? fc.shape.rounded(8 * scale)
              : const CircleBorder(),
        ),
        child: Center(
          child: FcIconView(
            icon,
            size: (fc.isApple ? 18 : 22) * scale,
            color: ink,
          ),
        ),
      ),
    );
  }
}

/// Supporting text, with the symbol and the color of a tone if it has one.
class ToneText extends StatelessWidget {
  const ToneText(
    this.text, {
    required this.style,
    this.tone,
    this.icon,
    this.maxLines,
    super.key,
  });

  final String text;
  final TextStyle style;
  final FcTone? tone;

  /// In place of the symbol of [tone].
  final FcIcon? icon;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final tone = this.tone;
    if (tone == null || tone == FcTone.neutral) {
      return NaturalText.label(text, maxLines: maxLines, style: style);
    }
    final fc = context.fc;
    final ink = fc.colors.tone(tone).ink;
    // The symbol has the color. A list in which several agents wait, or all
    // machines are connected, would be full of colored lines.
    final words = switch (tone) {
      FcTone.needsYou => fc.colors.text,
      FcTone.success => style.color,
      _ => ink,
    };
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              // Grows with the text, like everything inside of a paragraph.
              child: FcIconView(
                icon ?? iconOfTone(tone),
                size: style.fontSize! * 1.05,
                color: ink,
              ),
            ),
          ),
          wholeWordsIn(context, style, text),
        ],
      ),
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: style.copyWith(color: words),
    );
  }
}
