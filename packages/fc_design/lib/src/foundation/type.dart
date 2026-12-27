import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show TextTheme;

/// The text styles of the app, by role. Sizes are those of the platform and grow
/// with the user's setting; nothing in the app sets a literal size.
///
/// Styles carry no color: text inherits it, or a widget sets it from the roles.
@immutable
final class FcType {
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

  /// Apple's text styles at the default size, with the published tracking.
  static const ios = FcType(
    hero: TextStyle(
      fontSize: 34,
      height: 41 / 34,
      letterSpacing: 0.40,
      fontWeight: FontWeight.w700,
    ),
    largeTitle: TextStyle(
      fontSize: 34,
      height: 41 / 34,
      letterSpacing: 0.40,
      fontWeight: FontWeight.w700,
    ),
    title: TextStyle(
      fontSize: 22,
      height: 28 / 22,
      letterSpacing: -0.26,
      fontWeight: FontWeight.w700,
    ),
    heading: TextStyle(
      fontSize: 20,
      height: 25 / 20,
      letterSpacing: -0.45,
      fontWeight: FontWeight.w600,
    ),
    headline: TextStyle(
      fontSize: 17,
      height: 22 / 17,
      letterSpacing: -0.43,
      fontWeight: FontWeight.w600,
    ),
    body: TextStyle(
      fontSize: 17,
      height: 22 / 17,
      letterSpacing: -0.43,
      fontWeight: FontWeight.w400,
    ),
    reading: TextStyle(
      fontSize: 17,
      height: 25 / 17,
      letterSpacing: -0.43,
      fontWeight: FontWeight.w400,
    ),
    callout: TextStyle(
      fontSize: 15,
      height: 20 / 15,
      letterSpacing: -0.23,
      fontWeight: FontWeight.w400,
    ),
    footnote: TextStyle(
      fontSize: 13,
      height: 18 / 13,
      letterSpacing: -0.08,
      fontWeight: FontWeight.w400,
    ),
    caption: TextStyle(
      fontSize: 12,
      height: 16 / 12,
      letterSpacing: 0,
      fontWeight: FontWeight.w400,
    ),
    micro: TextStyle(
      fontSize: 11,
      height: 13 / 11,
      letterSpacing: 0.06,
      fontWeight: FontWeight.w500,
    ),
    button: TextStyle(
      fontSize: 17,
      height: 22 / 17,
      letterSpacing: -0.43,
      fontWeight: FontWeight.w600,
    ),
    code: TextStyle(
      fontFamily: 'Menlo',
      fontSize: 13.5,
      height: 20 / 13.5,
      letterSpacing: 0,
      fontWeight: FontWeight.w400,
    ),
  );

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
}
