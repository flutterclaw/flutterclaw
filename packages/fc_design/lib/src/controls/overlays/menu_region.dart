import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';
import '../../material/own_layer.dart';
import '../action.dart';
import '../haptics.dart';
import 'menu_route.dart';
import 'overlay.dart';

/// Opens a menu about its child on a long press, a right click and the menu key.
class MenuRegion extends StatefulWidget {
  const MenuRegion({
    required this.actions,
    required this.builder,
    this.radius,
    super.key,
  });

  /// Empty turns it off.
  final List<FcAction> actions;

  /// Corners of the lifted child on iOS.
  final double? radius;

  /// `open` is for screen readers, which have no long press of their own.
  final Widget Function(BuildContext context, VoidCallback open) builder;

  @override
  State<MenuRegion> createState() => _MenuRegionState();
}

class _MenuRegionState extends State<MenuRegion> {
  final _layer = GlobalKey();

  /// The child has a layer, so that a picture can be taken of it.
  var _held = false;

  /// The picture is over the page; the child itself must not be seen twice.
  var _lifted = false;

  void _hold(bool value) {
    if (_held != value && mounted) setState(() => _held = value);
  }

  Future<void> _open([Offset? global]) async {
    final fc = context.fc;
    final navigator = Navigator.of(context, rootNavigator: true);
    ui.Image? picture;
    if (fc.isApple) {
      final ratio = MediaQuery.devicePixelRatioOf(context);
      picture = _picture(ratio);
      if (picture == null) {
        // Opened without holding it first.
        _hold(true);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        picture = _picture(ratio);
      }
    }
    if (!mounted) return;
    if (picture != null) setState(() => _lifted = true);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final chosen = navigator.push(
      MenuRoute(
        actions: widget.actions,
        anchor: rectIn(navigator, context),
        at: global == null ? null : overlay.globalToLocal(global),
        picture: picture,
        radius: widget.radius ?? fc.shape.card,
        motion: fc.motion,
        isApple: fc.isApple,
        surroundings: Surroundings.of(context, navigator),
        onGone: () {
          picture?.dispose();
          if (mounted) setState(() => _lifted = _held = false);
        },
      ),
    );
    (await chosen)?.onSelected?.call();
  }

  ui.Image? _picture(double ratio) {
    final layer = _layer.currentContext?.findRenderObject();
    return layer is RenderOwnLayer ? layer.picture(ratio) : null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final wanted =
        event.logicalKey == LogicalKeyboardKey.contextMenu ||
        event.logicalKey == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed;
    if (!wanted || event is! KeyDownEvent || widget.actions.isEmpty) {
      return KeyEventResult.ignored;
    }
    _open();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final apple = context.fc.isApple;
    final enabled = widget.actions.isNotEmpty;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          if (enabled) ...{
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(debugOwner: this),
                  (recognizer) => recognizer
                    ..onLongPressDown = apple ? (_) => _hold(true) : null
                    ..onLongPressCancel = apple ? () => _hold(false) : null
                    ..onLongPressStart = (details) {
                      FcHaptics.lifted();
                      _open(details.globalPosition);
                    },
                ),
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  () => TapGestureRecognizer(
                    debugOwner: this,
                    allowedButtonsFilter: (buttons) =>
                        buttons == kSecondaryButton,
                  ),
                  (recognizer) =>
                      recognizer.onSecondaryTapUp = (details) =>
                          _open(details.globalPosition),
                ),
          },
        },
        child: Opacity(
          opacity: _lifted ? 0 : 1,
          alwaysIncludeSemantics: true,
          child: OwnLayer(
            key: _layer,
            enabled: _held || _lifted,
            child: widget.builder(context, _open),
          ),
        ),
      ),
    );
  }
}
