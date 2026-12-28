import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../app/fab.dart';
import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../balanced_text.dart';
import '../button.dart';
import '../ground.dart';
import '../tappable.dart';
import 'emblem.dart';
import 'tone_icon.dart';

/// A strip across the content that says what is wrong or worth knowing, with one
/// way to act on it.
class FcBanner extends StatelessWidget {
  const FcBanner({
    required this.tone,
    required this.text,
    this.icon,
    this.action,
    this.onAction,
    this.onClose,
    super.key,
  });

  final FcTone tone;
  final String text;

  /// Defaults to the symbol of [tone].
  final FcIcon? icon;

  final String? action;
  final VoidCallback? onAction;

  /// Adds a button that closes it.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tone = fc.colors.tone(this.tone);
    final style = fc.type.callout.copyWith(color: tone.onContainer);
    final line = MediaQuery.textScalerOf(context)
        .scale(style.fontSize! * style.height!);
    final symbol = line * 1.05;
    // The first line of text is in the middle of the smallest height.
    final inset = ((fc.target - line) / 2).clamp(FcSpace.x2, FcSpace.x4);
    // Large text fills the button, which then needs air of its own below it.
    final air = (inset - (fc.target - line) / 2).clamp(0.0, FcSpace.x2);
    final mark = Padding(
      padding: EdgeInsets.only(top: inset + (line - symbol) / 2),
      child: FcIconView(
        icon ?? iconOfTone(this.tone),
        size: symbol,
        color: tone.ink,
      ),
    );
    // A long word needs the whole width.
    final isStacked = hasHugeText(context);
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: tone.container,
          shape: fc.shape.rounded(fc.shape.card),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: FcSpace.x4,
            end: onClose == null ? FcSpace.x3 : 0,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isStacked) ...[mark, const SizedBox(width: FcSpace.x3)],
              Expanded(
                // The button moves below a text that needs the whole width.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  // The target of the button has space of its own above its words.
                  runSpacing: FcSpace.x1 - inset,
                  children: [
                    if (isStacked)
                      SizedBox(
                        width: double.infinity,
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: mark,
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: inset),
                      child: WholeWords(text, style: style),
                    ),
                    if (action case final action?)
                      Transform.translate(
                        // Its text lines up with the one above.
                        offset: Offset(
                          (Directionality.of(context) == TextDirection.rtl
                                  ? 1
                                  : -1) *
                              (fc.isApple ? FcSpace.x2 : FcSpace.x3),
                          0,
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: air),
                          child: FcButton(
                            label: action,
                            kind: FcButtonKind.plain,
                            size: FcButtonSize.small,
                            tint: _inkOnly(tone),
                            onPressed: onAction,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (onClose != null)
                FcIconButton(
                  icon: FcIcon.close,
                  label: context.strings.close,
                  size: FcButtonSize.small,
                  tint: _inkOnly(tone),
                  onPressed: onClose,
                ),
            ],
          ),
        ),
      ),
    );
  }

  static HueColors _inkOnly(ToneColors tone) => HueColors(
    solid: tone.onContainer,
    onSolid: tone.container,
    container: tone.container,
    onContainer: tone.onContainer,
    orb: const [],
  );
}

/// What a page shows when there is nothing to show, and how that changes.
///
/// Stands in the middle of the space it gets. Put it into something that scrolls:
/// with large text it can be higher than the screen.
class FcEmpty extends StatelessWidget {
  const FcEmpty({
    required this.title,
    this.text,
    this.art,
    this.icon,
    this.action,
    this.onAction,
    this.isQuiet = false,
    super.key,
  });

  final String title;
  final String? text;

  /// The pane next to a list while nothing is open. Something is there to look
  /// at, only not here, so on iOS it stays in the background.
  final bool isQuiet;

  /// In place of [icon]: an orb, a picture.
  final Widget? art;

  final FcIcon? icon;

  /// Not shown if the button that floats above the page says the same.
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final action = FabScope.labelOf(context) == this.action
        ? null
        : this.action;
    return Center(
      // Where the letters need more than there is between the bars.
      child: SingleChildScrollView(
        primary: false,
        padding: MediaQuery.paddingOf(context),
        child: _NoWiderThan(
          // As many letters in a line whatever their size.
          36 * MediaQuery.textScalerOf(context).scale(10),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: hasHugeText(context) ? FcSpace.x4 : FcSpace.x6,
              vertical: FcSpace.x6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (art != null)
                  art!
                else if (icon != null)
                  fc.isApple
                      ? FcIconView(
                          icon!,
                          size: 52,
                          color: fc.colors.textTertiary,
                        )
                      : FcEmblem(icon!),
                if (art != null || icon != null)
                  const SizedBox(height: FcSpace.x4),
                Semantics(
                  header: true,
                  child: FcBalancedText(
                    title,
                    style: fc.isApple && isQuiet
                        ? fc.type.heading.copyWith(
                            color: fc.colors.textSecondary,
                          )
                        : fc.type.title.copyWith(color: fc.colors.text),
                  ),
                ),
                if (text case final text?) ...[
                  const SizedBox(height: FcSpace.x2),
                  FcBalancedText(
                    text,
                    style: fc.type.callout.copyWith(
                      color: fc.colors.textSecondary,
                    ),
                  ),
                ],
                if (action != null) ...[
                  const SizedBox(height: FcSpace.x5),
                  FcButton(
                    label: action,
                    kind: FcButtonKind.secondary,
                    onPressed: onAction,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Limits the width, also when it is only asked how high it would be.
/// [ConstrainedBox] then answers for the whole width, and a sliver that fills
/// the rest of a page gives long texts too little room.
class _NoWiderThan extends SingleChildRenderObjectWidget {
  const _NoWiderThan(this.width, {required super.child});

  final double width;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNoWiderThan(width);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderNoWiderThan renderObject,
  ) => renderObject.additionalConstraints = BoxConstraints(maxWidth: width);
}

class _RenderNoWiderThan extends RenderConstrainedBox {
  _RenderNoWiderThan(double width)
    : super(additionalConstraints: BoxConstraints(maxWidth: width));

  @override
  double computeMinIntrinsicHeight(double width) => super
      .computeMinIntrinsicHeight(additionalConstraints.constrainWidth(width));

  @override
  double computeMaxIntrinsicHeight(double width) => super
      .computeMaxIntrinsicHeight(additionalConstraints.constrainWidth(width));
}

/// Something that stands on its own: a request, a result, a failure.
class FcCard extends StatelessWidget {
  const FcCard({
    required this.child,
    this.padding,
    this.tone,
    this.ground,
    this.onTap,
    this.semanticLabel,
    super.key,
  });

  final Widget child;

  /// Null for the usual 16.
  final EdgeInsetsGeometry? padding;

  /// Tints the card.
  final FcTone? tone;

  /// In place of the usual color, without a change of what stands on it.
  final Color? ground;

  final VoidCallback? onTap;

  /// In place of the content, for a card that is one button.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tone = this.tone == null ? null : fc.colors.tone(this.tone!);
    Widget content = Padding(
      padding: padding ?? const EdgeInsets.all(FcSpace.x4),
      child: child,
    );
    if (tone != null) {
      content = DefaultTextStyle.merge(
        style: TextStyle(color: tone.onContainer),
        child: IconTheme.merge(
          data: IconThemeData(color: tone.onContainer),
          child: content,
        ),
      );
    }
    return Semantics(
      container: true,
      button: onTap != null ? true : null,
      label: semanticLabel,
      onTap: onTap,
      child: TappableSurface(
        color:
            tone?.container ??
            ground ??
            (fc.isApple ? fc.colors.card : context.cardColor),
        // White on white needs an edge.
        side:
            tone == null &&
                (fc.colors.highContrast || fc.isApple && !OnGroups.of(context))
            ? hairline(context)
            : BorderSide.none,
        radius: fc.shape.card,
        onTap: onTap,
        child: InCard(
          child: semanticLabel == null
              ? content
              : ExcludeSemantics(child: content),
        ),
      ),
    );
  }
}

/// A well inside of a card or a page, for code and previews.
class FcWell extends StatelessWidget {
  const FcWell({required this.child, this.padding, super.key});

  final Widget child;

  /// Null for the usual 12.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DecoratedBox(
      decoration: ShapeDecoration(
        // On a dark card the color of the page is the only one that is lower.
        color: switch ((fc.isApple, fc.colors.isDark)) {
          (true, true) => fc.colors.fill,
          (true, false) => fc.colors.well,
          (false, _) => context.wellColor,
        },
        shape: fc.shape.rounded(
          fc.shape.well,
          side: fc.colors.highContrast ? hairline(context) : BorderSide.none,
        ),
      ),
      child: Padding(
        padding: padding ?? const EdgeInsets.all(FcSpace.x3),
        child: child,
      ),
    );
  }
}
