import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoColors, CupertinoDynamicColor;
import 'package:flutter/widgets.dart';

import '../foundation/colors.dart';

/// Colors that only the system controls of iOS have.
extension AppleControlColors on FcColors {
  Color _resolve(CupertinoDynamicColor color) =>
      switch ((isDark, highContrast)) {
        (false, false) => color.color,
        (true, false) => color.darkColor,
        (false, true) => color.highContrastColor,
        (true, true) => color.darkHighContrastColor,
      };

  /// The track of a switch that is on.
  Color get switchOn => _resolve(CupertinoColors.systemGreen);

  /// The track of a switch that is off, and of a slider.
  Color get switchOff =>
      _resolve(CupertinoColors.tertiaryLabel).withValues(alpha: 0.3);

  /// The part of a switch or a slider that moves.
  Color get thumb => CupertinoColors.white;

  /// The chosen segment, which is lighter than the track in both appearances.
  Color get segment => isDark
      ? CupertinoColors.systemGrey.darkColor.withValues(alpha: 0.6)
      : CupertinoColors.white;
}
