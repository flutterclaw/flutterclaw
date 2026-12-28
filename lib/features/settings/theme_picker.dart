import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// The rows of a section for choosing light, dark, or what the phone does: a
/// small picture of the app for each, or plain rows where the text is too large
/// to fit under three pictures side by side.
List<Widget> themeRows(
  BuildContext context, {
  required FcAppearance value,
  required ValueChanged<FcAppearance> onChanged,
}) {
  final words = context.words;
  String label(FcAppearance appearance) => switch (appearance) {
    FcAppearance.system => words.settingsSystemDefault,
    FcAppearance.light => words.settingsLookLight,
    FcAppearance.dark => words.settingsLookDark,
  };
  if (MediaQuery.textScalerOf(context).scale(1) > 1.4) {
    return [
      for (final appearance in FcAppearance.values)
        FcCheckRow.single(
          title: label(appearance),
          selected: appearance == value,
          onTap: () => onChanged(appearance),
        ),
    ];
  }
  return [
    FcRowSurface(
      padding: const EdgeInsets.all(FcSpace.x4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x3,
        children: [
          for (final appearance in FcAppearance.values)
            Expanded(
              child: _Choice(
                appearance: appearance,
                label: label(appearance),
                isChosen: appearance == value,
                onTap: () => onChanged(appearance),
              ),
            ),
        ],
      ),
    ),
  ];
}

class _Choice extends StatefulWidget {
  const _Choice({
    required this.appearance,
    required this.label,
    required this.isChosen,
    required this.onTap,
  });

  final FcAppearance appearance;
  final String label;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = context.fc.shape;
    final ring = widget.isChosen || _isFocused;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: widget.isChosen,
      label: widget.label,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: FocusableActionDetector(
        onShowFocusHighlight: (shows) => setState(() => _isFocused = shows),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Column(
            spacing: FcSpace.x2,
            children: [
              AspectRatio(
                aspectRatio: 0.72,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: ShapeDecoration(
                    shape: shape.rounded(
                      shape.well,
                      side: BorderSide(
                        color: ring ? colors.accent : colors.line,
                        width: ring ? FcSpace.x1 * 0.75 : 1,
                      ),
                    ),
                  ),
                  child: ClipPath(
                    clipper: ShapeBorderClipper(
                      shape: shape.rounded(shape.well),
                    ),
                    child: switch (widget.appearance) {
                      FcAppearance.light => const _Miniature(Brightness.light),
                      FcAppearance.dark => const _Miniature(Brightness.dark),
                      FcAppearance.system => const Stack(
                        fit: StackFit.expand,
                        children: [
                          _Miniature(Brightness.light),
                          ClipRect(
                            clipper: _EndHalf(),
                            child: _Miniature(Brightness.dark),
                          ),
                        ],
                      ),
                    },
                  ),
                ),
              ),
              WholeWords(
                widget.label,
                textAlign: TextAlign.center,
                style: context.type.footnote.copyWith(
                  color: widget.isChosen ? colors.text : colors.textSecondary,
                  fontWeight: widget.isChosen ? FontWeight.w600 : null,
                ),
              ),
              ExcludeSemantics(child: _Radio(isChosen: widget.isChosen)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Radio extends StatelessWidget {
  const _Radio({required this.isChosen});

  final bool isChosen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: FcSpace.x5,
      height: FcSpace.x5,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isChosen ? colors.accent : null,
        border: isChosen ? null : Border.all(color: colors.outline, width: 1.5),
      ),
      child: isChosen
          ? FcIconView(FcIcon.check, size: FcSpace.x3, color: colors.onAccent)
          : null,
    );
  }
}

/// The half of a box that is read second.
class _EndHalf extends CustomClipper<Rect> {
  const _EndHalf();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(size.width / 2, 0, size.width, size.height);

  @override
  bool shouldReclip(_EndHalf oldClipper) => false;
}

/// A chat in a few shapes, in the colors of one brightness.
class _Miniature extends StatelessWidget {
  const _Miniature(this.brightness);

  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final colors = context.fc.isApple
        ? FcColors.ios(brightness: brightness)
        : FcColors.material(fcBrandScheme(brightness));
    final hue = AgentHue.wing.colors(brightness);
    Widget bar(double width, Color color, {double height = FcSpace.x2}) =>
        FractionallySizedBox(
          widthFactor: width,
          child: Container(
            height: height,
            decoration: ShapeDecoration(
              color: color,
              shape: context.fc.shape.rounded(height),
            ),
          ),
        );
    return ColoredBox(
      color: colors.page,
      child: Padding(
        padding: const EdgeInsets.all(FcSpace.x2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                width: FcSpace.x4,
                height: FcSpace.x4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: hue.orb),
                ),
              ),
            ),
            const Spacer(),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: bar(0.7, hue.container, height: FcSpace.x5),
            ),
            const SizedBox(height: FcSpace.x2),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: bar(0.85, colors.textTertiary),
            ),
            const SizedBox(height: FcSpace.x1),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: bar(0.6, colors.textTertiary),
            ),
            const Spacer(),
            bar(1, colors.fill, height: FcSpace.x5),
          ],
        ),
      ),
    );
  }
}
