import 'package:flutter/widgets.dart';

import '../../app/native/native_dialogs.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../pressable.dart';
import 'dialog_field.dart';
import 'dialog_place.dart';
import 'dialog_route.dart';
import 'overlay.dart';

const double _radius = 34;
const double _inset = FcSpace.x4;

/// The alert of iOS 26, for where UIKit cannot draw it.
class AppleAlert extends StatelessWidget {
  const AppleAlert(this.content, {super.key});

  final DialogContent content;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DialogPlace(
      width: 320,
      margin: const EdgeInsets.all(FcSpace.x4),
      label: content.title,
      child: ApplePanel(
        radius: _radius,
        child: DialogAnswers(
          content: content,
          builder: (context, field, choose) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(30, 22, 30, FcSpace.x5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: FcSpace.x2,
                    children: [
                      Text(content.title, style: fc.type.headline),
                      if (content.message case final message?)
                        Text(
                          message,
                          style: fc.type.callout.copyWith(
                            color: fc.colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (field != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    _inset,
                    0,
                    _inset,
                    FcSpace.x4,
                  ),
                  child: field,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, _inset),
                child: _Buttons(content.buttons, choose),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An action sheet with its way out at the end.
class AppleActionSheet extends StatelessWidget {
  const AppleActionSheet(this.content, {super.key});

  final DialogContent content;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DialogPlace(
      width: 400,
      margin: const EdgeInsets.all(FcSpace.x2),
      alignment: Alignment.bottomCenter,
      label: content.title,
      child: ApplePanel(
        radius: _radius,
        child: DialogAnswers(
          content: content,
          builder: (context, _, choose) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (content.title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(30, FcSpace.x5, 30, 0),
                  child: Text(
                    content.title,
                    textAlign: TextAlign.center,
                    style: fc.type.footnote.copyWith(
                      color: fc.colors.textSecondary,
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.all(_inset),
                  child: _Buttons(content.buttons, choose, stacked: true),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons(this.buttons, this.choose, {this.stacked = false});

  final List<FcNativeButton> buttons;
  final VoidCallback? Function(int index) choose;
  final bool stacked;

  static const double _side = FcSpace.x4;

  /// Two short answers stand side by side.
  bool _fits(BuildContext context, double width) {
    if (buttons.length != 2) return false;
    final room = (width - FcSpace.x2) / 2 - _side * 2;
    for (final button in buttons) {
      final painter = TextPainter(
        text: TextSpan(
          text: button.label,
          style: DefaultTextStyle.of(context).style.merge(context.type.button),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final fits = painter.width <= room;
      painter.dispose();
      if (!fits) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final all = [
        for (final (i, button) in buttons.indexed)
          _Button(button, onTap: choose(i)),
      ];
      if (!stacked && _fits(context, constraints.maxWidth)) {
        return Row(
          spacing: FcSpace.x2,
          children: [for (final button in all) Expanded(child: button)],
        );
      }
      return Column(
        spacing: FcSpace.x2,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // On top of each other, the way out is the last one.
        children: stacked ? all : all.reversed.toList(),
      );
    },
  );
}

class _Button extends StatelessWidget {
  const _Button(this.button, {required this.onTap});

  final FcNativeButton button;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final (fill, ink) = switch (button) {
      _ when onTap == null => (colors.fill, colors.textTertiary),
      FcNativeButton(preferred: true) => (colors.accent, colors.onAccent),
      FcNativeButton(role: FcNativeButtonRole.destructive) => (
        colors.fill,
        colors.tone(FcTone.danger).ink,
      ),
      _ => (colors.fill, colors.text),
    };
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      label: button.label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        builder: (context, state) => FocusRing(
          visible: state.focused,
          radius: FcSpace.x6,
          child: Container(
            constraints: const BoxConstraints(minHeight: FcSpace.x12),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(
              horizontal: _Buttons._side,
              vertical: FcSpace.x2,
            ),
            decoration: ShapeDecoration(
              color: state.pressed
                  ? Color.alphaBlend(colors.pressed, fill)
                  : fill,
              shape: const StadiumBorder(),
            ),
            child: Text(
              button.label,
              textAlign: TextAlign.center,
              style: fc.type.button.copyWith(color: ink),
            ),
          ),
        ),
      ),
    );
  }
}
