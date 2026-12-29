import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../app/edge_frame.dart' show BottomRoom;
import '../../app/strings.dart';
import '../../controls/feedback/spinner.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../../material/soft_size.dart';
import '../quiet.dart';
import '../work/foldable.dart';
import 'audience_line.dart';

/// The place of the composer in a page, with the lines [above] it.
class ComposerFrame extends StatelessWidget {
  const ComposerFrame({
    required this.above,
    required this.builder,
    this.audience,
    super.key,
  });

  final List<Widget> above;

  /// The last of the lines. Always there: without it something could be said to
  /// somebody by accident.
  final FcAudience? audience;

  /// Builds the capsule. It should not be higher than [room]. With [isLow] there is
  /// none for buttons below the text, as on a phone that lies on its side while the
  /// keyboard is there.
  final Widget Function(
    BuildContext context,
    double room, {
    required bool isLow,
  })
  builder;

  static const double _gap = FcSpace.x2;

  @override
  Widget build(BuildContext context) {
    final sides = MediaQuery.paddingOf(context);
    final room = math.max(0.0, BottomRoom.of(context) - 2 * _gap);
    final isLow = room < 100 + MediaQuery.textScalerOf(context).scale(44);
    final lines = [
      if (!isLow) ...above,
      if (audience case final audience?) AudienceLine(audience, isLow: isLow),
    ];
    // Many large lines would push the capsule below the keyboard.
    const share = 0.4;
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        // The capsule is as wide as the text of the messages.
        constraints: const BoxConstraints(
          maxWidth: FcSpace.column + 2 * FcSpace.x4,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            FcSpace.x4 + sides.left,
            _gap,
            FcSpace.x4 + sides.right,
            _gap,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: room * share),
                child: SingleChildScrollView(
                  reverse: true,
                  primary: false,
                  clipBehavior: Clip.none,
                  child: ComposerDock(children: lines),
                ),
              ),
              Flexible(
                child: builder(
                  context,
                  lines.isEmpty ? room : room * (1 - share),
                  isLow: isLow,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The surface above the composer that holds its lines.
class ComposerDock extends StatelessWidget {
  const ComposerDock({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    return SoftSize(
      alignment: Alignment.bottomCenter,
      clip: Clip.none,
      child: children.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: FcSpace.x2),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: colors.raised,
                  shape: fc.shape.rounded(
                    fc.shape.card,
                    side: fc.isApple || colors.highContrast
                        ? hairline(context)
                        : BorderSide.none,
                  ),
                  shadows: fc.isApple
                      ? [
                          BoxShadow(
                            color: colors.shadow,
                            blurRadius: FcSpace.x4,
                            offset: const Offset(0, FcSpace.x1),
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, child) in children.indexed) ...[
                      if (index > 0)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: FcSpace.x4,
                          ),
                          child: SizedBox(
                            height: hairline(context).width,
                            child: ColoredBox(color: colors.line),
                          ),
                        ),
                      child,
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}

/// One line of a [ComposerDock]: a symbol, words, and what can be done.
class DockLine extends StatelessWidget {
  const DockLine({
    required this.icon,
    required this.child,
    this.leading,
    this.busy = false,
    this.tone,
    this.trailing,
    this.hasButton = false,
    this.isLow = false,
    super.key,
  });

  final FcIcon icon;

  /// In place of [icon].
  final Widget? leading;
  final bool busy;

  /// [child] ends with a button, which has room for a finger of its own. The symbol
  /// stands next to the first line then.
  final bool hasButton;
  final FcTone? tone;

  /// Only as high as its words, where nearly nothing is left beside the keyboard.
  final bool isLow;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = symbolSize(context, 20);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: isLow ? 0 : context.fc.target),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: FcSpace.x4),
        child: Row(
          crossAxisAlignment: hasButton
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Padding(
              padding: EdgeInsets.only(top: hasButton ? 10 : 0),
              child:
                  leading ??
                  (busy
                      ? SizedBox.square(
                          dimension: size,
                          child: FcSpinner(size: size),
                        )
                      : FcIconView(
                          icon,
                          size: size,
                          color: tone == null
                              ? colors.textSecondary
                              : colors.tone(tone!).ink,
                        )),
            ),
            const SizedBox(width: FcSpace.x3),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  top: isLow ? FcSpace.x1 : 10,
                  bottom: hasButton
                      ? 0
                      : isLow
                      ? FcSpace.x1
                      : 10,
                ),
                child: child,
              ),
            ),
            trailing ?? const SizedBox(width: FcSpace.x4),
          ],
        ),
      ),
    );
  }
}

/// The title of a line that opens.
class FoldingLine extends StatelessWidget {
  const FoldingLine({
    required this.icon,
    required this.text,
    required this.open,
    required this.onTap,
    this.leading,
    super.key,
  });

  final FcIcon icon;

  /// In place of [icon].
  final Widget? leading;
  final String text;

  /// Null if there is nothing to open.
  final bool? open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final open = this.open;
    return MergeSemantics(
      child: Semantics(
        container: true,
        button: onTap == null ? null : true,
        expanded: open,
        onTap: onTap,
        onTapHint: switch (open) {
          null => null,
          true => context.strings.collapse,
          false => context.strings.expand,
        },
        child: TappableSurface(
          color: colors.raised.withValues(alpha: 0),
          radius: context.fc.shape.card,
          onTap: onTap,
          child: DockLine(
            icon: icon,
            leading: leading,
            trailing: open == null
                ? null
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: FcSpace.x3),
                    child: FoldArrow(open: open),
                  ),
            child: WholeWords(
              text,
              style: context.type.callout.copyWith(color: colors.text),
            ),
          ),
        ),
      ),
    );
  }
}
