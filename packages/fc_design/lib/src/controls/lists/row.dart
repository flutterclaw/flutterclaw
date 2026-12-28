import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import 'row_tile.dart';

/// One row of a group: what it is, more about it, its value, where it leads.
///
/// Grows with its text. A value that does not fit next to the title moves below
/// it. Also works outside of a section, as a group of its own.
class FcRow extends StatelessWidget {
  const FcRow({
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
    this.onTap,
    this.disclosure,
    this.selected = false,
    this.destructive = false,
    this.busy = false,
    this.enabled = true,
    this.menu = const [],
    this.maxTitleLines,
    this.maxSubtitleLines,
    this.semanticLabel,
    super.key,
  });

  final String title;
  final String? subtitle;

  /// Colors the subtitle and puts the symbol of the tone in front of it.
  final FcTone? subtitleTone;

  /// In place of [icon]: an orb, a picture. 28 to 44 high.
  final Widget? leading;

  final FcIcon? icon;

  /// Puts the icon on a small tile of this tone.
  final FcTone? iconTone;

  /// Puts the icon on a small tile that says nothing by its color, for a thing
  /// rather than a setting: a machine, a program.
  final bool iconTile;

  /// The color of that tile on Android, from the wallpaper. iOS has one gray.
  final FcTileRole tileRole;

  /// The current setting, at the end of the row.
  final String? value;

  /// A control at the end of the row. Stays reachable on its own.
  final Widget? trailing;

  /// Null for a row that only informs.
  final VoidCallback? onTap;

  /// Whether an arrow shows that a tap leads to another page. By default a row
  /// that can be tapped has one on iOS; Android has none.
  final bool? disclosure;

  /// The row whose page is shown next to the list.
  final bool selected;

  final bool destructive;

  /// Shows that it is at work and takes no taps.
  final bool busy;

  final bool enabled;

  /// Opens on a long press and on a right click.
  final List<FcAction> menu;

  /// Null for as many as it takes. Large text gets more of them.
  final int? maxTitleLines;
  final int? maxSubtitleLines;

  /// In place of the texts, for screen readers.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => RowTile(
    title: title,
    subtitle: subtitle,
    subtitleTone: subtitleTone,
    leading: leading,
    icon: icon,
    iconTone: iconTone,
    iconTile: iconTile,
    tileRole: tileRole,
    value: value,
    trailing: trailing,
    onTap: onTap,
    disclosure: disclosure ?? (onTap != null && context.fc.isApple),
    selected: selected,
    destructive: destructive,
    busy: busy,
    enabled: enabled,
    menu: menu,
    maxTitleLines: maxTitleLines,
    maxSubtitleLines: maxSubtitleLines,
    semanticLabel: semanticLabel,
  );
}
