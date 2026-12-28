import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show TextTheme;

/// The text styles of the app, by role. Sizes are those of the platform and grow
/// with the user's setting; nothing in the app sets a literal size.
///
/// Styles carry no color: text inherits it, or a widget sets it from the roles.
@immutable
final class FcType {
  /// The Material type scale. [theme] must come from `Typography.material2025`,
  /// which is what fills the emphasized styles.
  factory FcType.material(TextTheme theme) {
    // The theme carries colors; ours are set by the widgets.
    TextStyle role(TextStyle? style) => TextStyle(
      fontFamily: style!.fontFamily,
      fontSize: style.fontSize,
      height: style.height,
      letterSpacing: style.letterSpacing,
      fontWeight: style.fontWeight,
      leadingDistribution: TextLeadingDistribution.even,
    );
    return FcType(
      hero: role(theme.displaySmallEmphasized),
      largeTitle: role(theme.displaySmall),
      title: role(theme.titleLargeEmphasized),
      heading: role(theme.titleLarge),
      headline: role(theme.bodyLargeEmphasized),
      body: role(theme.bodyLarge),
      reading: role(theme.bodyLarge),
      callout: role(theme.bodyMedium),
      footnote: role(theme.bodySmall),
      caption: role(theme.labelMedium),
      micro: role(theme.labelSmall),
      button: role(theme.labelLarge),
      code: role(theme.bodyMedium).copyWith(
        fontFamily: 'monospace',
        fontSize: 13.5,
        height: 20 / 13.5,
        letterSpacing: 0,
      ),
    );
  }

  const FcType({
    required this.hero,
    required this.largeTitle,
    required this.title,
    required this.heading,
    required this.headline,
    required this.body,
    required this.reading,
    required this.callout,
    required this.footnote,
    required this.caption,
    required this.micro,
    required this.button,
    required this.code,
  });

  /// Apple's text styles, for text that the user's setting makes [scale] times as
  /// large. They are wrong for a text with another scale.
  ///
  /// The system font changes with its size: from 17 to 28 points its letters
  /// move together and get finer. UIKit does that by itself, Flutter does not, so
  /// it is part of the style, see [_AppleFace].
  factory FcType.apple({double scale = 1}) {
    // The system lets a title grow only to [most] points: a word of one that is
    // three times as large is wider than the phone.
    TextStyle role(
      double size,
      double line,
      FontWeight weight, {
      double most = double.infinity,
    }) {
      final own = math.min(size, most / scale);
      final face = _AppleFace.of(own * scale);
      return TextStyle(
        fontFamily: face.family,
        fontSize: own,
        height: line / size,
        letterSpacing: face.spacing,
        fontWeight: weight,
      );
    }

    const regular = FontWeight.w400;
    const semibold = FontWeight.w600;
    const bold = FontWeight.w700;
    return FcType(
      hero: role(34, 41, bold, most: 60),
      largeTitle: role(34, 41, bold, most: 60),
      title: role(22, 28, bold, most: 56),
      heading: role(20, 25, semibold, most: 55),
      headline: role(17, 22, semibold),
      body: role(17, 22, regular),
      reading: role(17, 25, regular),
      callout: role(15, 20, regular),
      footnote: role(13, 18, regular),
      caption: role(12, 16, regular),
      micro: role(11, 13, FontWeight.w500),
      button: role(17, 22, semibold),
      code: const TextStyle(
        fontFamily: 'Menlo',
        fontSize: 13.5,
        height: 20 / 13.5,
        letterSpacing: 0,
        fontWeight: regular,
      ),
    );
  }

  /// The greeting of an empty chat and the first page of the setup.
  final TextStyle hero;

  /// Title of a destination.
  final TextStyle largeTitle;

  /// Title of an empty state or a sheet, first heading inside of a reply.
  final TextStyle title;

  /// Section inside of a page, second heading inside of a reply.
  final TextStyle heading;

  /// The name in a row, a section header, anything that stands out in body size.
  final TextStyle headline;

  /// Rows, fields and controls.
  final TextStyle body;

  /// Running text of a chat, with more air between lines than [body].
  final TextStyle reading;

  /// Second line of a row, steps of the agent, supporting text.
  final TextStyle callout;

  /// Section footers and times.
  final TextStyle footnote;

  /// Labels on chips and badges.
  final TextStyle caption;

  /// The smallest text allowed: tab labels.
  final TextStyle micro;

  final TextStyle button;

  /// Code, commands and output.
  final TextStyle code;

  /// [style] in italics.
  ///
  /// On iOS the engine finds the italic of the system font and slants it once
  /// more. The cut for large sizes has no italic there, so it is slanted once.
  TextStyle slanted(TextStyle style) {
    final slanted = style.copyWith(fontStyle: FontStyle.italic);
    return style.fontFamily != _AppleFace.text
        ? slanted
        : slanted.copyWith(
            fontFamily: _AppleFace.display,
            letterSpacing: _AppleFace.displaySpacing,
          );
  }
}

/// One of the two cuts of the system font of iOS that Flutter can name, with the
/// space between its letters at a size.
///
/// The published table belongs to a font that changes continuously from 17 to 28
/// points. The cuts are its two ends, so in between the spacing makes up for the
/// difference.
final class _AppleFace {
  const _AppleFace(this.family, this.spacing);

  /// The face for text shown with [size] points.
  factory _AppleFace.of(double size) => size < 19.5
      ? _AppleFace(text, _between(_textSpacing, size))
      : _AppleFace(display, _between(_displaySpacing, size));

  static const text = 'CupertinoSystemText';
  static const display = 'CupertinoSystemDisplay';

  /// Of the display cut, up to the size of headlines.
  static const double displaySpacing = 0.38;

  static const _textSpacing = [
    (11.0, 0.06), (12.0, 0.0), (13.0, -0.08), (14.0, -0.15), //
    (15.0, -0.23), (16.0, -0.31), (17.0, -0.43), (20.0, -0.6),
  ];
  static const _displaySpacing = [
    (20.0, displaySpacing), (22.0, 0.35), (34.0, 0.37), //
    (44.0, 0.35), (80.0, 0.0),
  ];

  final String family;
  final double spacing;

  static double _between(List<(double, double)> table, double size) {
    var (lastSize, last) = table.first;
    for (final (nextSize, next) in table) {
      if (size <= nextSize) {
        if (nextSize == lastSize) return next;
        final part = (size - lastSize) / (nextSize - lastSize);
        return last + (next - last) * part.clamp(0, 1);
      }
      (lastSize, last) = (nextSize, next);
    }
    return last;
  }
}
