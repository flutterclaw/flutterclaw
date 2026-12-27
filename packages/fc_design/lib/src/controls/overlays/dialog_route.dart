import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/native/native_dialogs.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import 'dialog_apple.dart';
import 'dialog_material.dart';
import 'overlay.dart';

/// What a dialog says and asks, in the terms of the system's own alert, so that
/// both look and answer the same.
@immutable
final class DialogContent {
  const DialogContent({
    required this.title,
    required this.buttons,
    this.message,
    this.field,
  });

  final String title;
  final String? message;
  final List<FcNativeButton> buttons;
  final FcNativeField? field;
}

/// A dialog that Flutter draws: always on Android, and on iOS where UIKit cannot
/// be asked. Pops with the button, or null when it was closed without one.
class DialogRoute extends PopupRoute<FcNativeAnswer> {
  DialogRoute({
    required this.content,
    required this.fc,
    required this.closeLabel,
    required this.surroundings,
    this.builder,
  });

  final DialogContent content;
  final FcThemeData fc;
  final String closeLabel;
  final Surroundings surroundings;

  /// In place of the dialog of the platform.
  final Widget Function(DialogContent content)? builder;

  static const _alert = SpringDescription(
    mass: 1,
    stiffness: 524,
    damping: 45.8,
  );

  FcMotion get _motion => fc.motion;

  @override
  Duration get transitionDuration =>
      _motion.duration(_motion.reduced ? FcMove.fade : FcMove.regular);

  @override
  Duration get reverseTransitionDuration => _motion.duration(FcMove.fade);

  @override
  Simulation? createSimulation({required bool forward}) =>
      _motion.reduced || !forward
      ? null
      : SpringSimulation(
          fc.isApple ? _alert : _motion.spring(FcMove.regular),
          controller!.value,
          1,
          controller!.velocity,
          snapToEnd: true,
          tolerance: const Tolerance(distance: 0.005, velocity: 0.05),
        );

  @override
  Color? get barrierColor => fc.colors.scrim;

  /// An alert of iOS wants an answer; Android lets go of it.
  @override
  bool get barrierDismissible => !fc.isApple || builder != null;

  @override
  String? get barrierLabel => closeLabel;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => surroundings.wrap(
    _Answers(
      content: content,
      child:
          builder?.call(content) ??
          (fc.isApple ? AppleAlert(content) : MaterialFcDialog(content)),
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = animation.value;
      // It leaves by fading alone.
      final still =
          _motion.reduced || animation.status == AnimationStatus.reverse;
      final from = fc.isApple ? 1.2 : 0.9;
      return Opacity(
        opacity: t.clamp(0, 1),
        child: Transform.scale(
          scale: still ? 1 : from + (1 - from) * t,
          child: child,
        ),
      );
    },
    child: child,
  );
}

/// Return chooses the preferred button while no other has the focus. Escape
/// cancels, also on iOS where a tap outside does not.
class _Answers extends StatelessWidget {
  const _Answers({required this.content, required this.child});

  final DialogContent content;
  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      DismissIntent: CallbackAction<DismissIntent>(
        onInvoke: (_) => Navigator.maybePop(context),
      ),
    },
    child: Focus(
      autofocus: content.field == null,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: (node, event) {
        final index = content.buttons.indexWhere((button) => button.preferred);
        if (index < 0 ||
            !node.hasPrimaryFocus ||
            event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.enter &&
                event.logicalKey != LogicalKeyboardKey.numpadEnter) {
          return KeyEventResult.ignored;
        }
        Navigator.pop(context, (index: index, text: ''));
        return KeyEventResult.handled;
      },
      child: child,
    ),
  );
}
