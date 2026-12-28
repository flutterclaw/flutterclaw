import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../pressable.dart';

/// The keyboard for the wheels in [child], which know only a finger and a screen
/// reader: left and right go to another wheel, up and down turn it.
class WheelKeys extends StatefulWidget {
  const WheelKeys({required this.child, super.key});

  final Widget child;

  @override
  State<WheelKeys> createState() => _WheelKeysState();
}

class _WheelKeysState extends State<WheelKeys> {
  var _focused = false;
  var _chosen = 0;

  /// The wheel that the keys turn, in this widget.
  Rect? _ring;

  /// From left to right.
  List<({Rect place, FixedExtentScrollController controller})> _wheels() {
    final wheels = <({Rect place, FixedExtentScrollController controller})>[];
    final area = context.findRenderObject()! as RenderBox;
    void visit(Element element) {
      if (element.widget case ListWheelScrollView(
        :final FixedExtentScrollController controller,
      )) {
        final box = element.renderObject! as RenderBox;
        final corner = box.localToGlobal(Offset.zero, ancestor: area);
        wheels.add((place: corner & box.size, controller: controller));
      } else {
        element.visitChildElements(visit);
      }
    }

    context.visitChildElements(visit);
    return wheels
      ..sort((one, other) => one.place.left.compareTo(other.place.left));
  }

  void _show(bool focused) => setState(() {
    _focused = focused;
    _go(0);
  });

  void _go(int by) {
    final wheels = _wheels();
    if (wheels.isEmpty) return;
    _chosen = (_chosen + by).clamp(0, wheels.length - 1);
    _ring = wheels[_chosen].place;
  }

  void _turn(int by) {
    final wheels = _wheels();
    if (_chosen >= wheels.length) return;
    final controller = wheels[_chosen].controller;
    final item = controller.selectedItem + by;
    final motion = context.fc.motion;
    if (motion.reduced) {
      controller.jumpToItem(item);
    } else {
      controller.animateToItem(
        item,
        duration: motion.duration(FcMove.quick),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    // A screen reader goes to each wheel.
    includeFocusSemantics: false,
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.arrowLeft): _WheelIntent(aside: -1),
      SingleActivator(LogicalKeyboardKey.arrowRight): _WheelIntent(aside: 1),
      SingleActivator(LogicalKeyboardKey.arrowUp): _WheelIntent(turn: -1),
      SingleActivator(LogicalKeyboardKey.arrowDown): _WheelIntent(turn: 1),
    },
    actions: {
      _WheelIntent: CallbackAction<_WheelIntent>(
        onInvoke: (intent) => intent.turn != 0
            ? _turn(intent.turn)
            : setState(() => _go(intent.aside)),
      ),
    },
    onShowFocusHighlight: _show,
    child: Stack(
      children: [
        widget.child,
        if (_ring case final ring? when _focused)
          Positioned.fromRect(
            rect: ring,
            child: IgnorePointer(
              child: FocusRing(
                visible: true,
                radius: context.fc.shape.well,
                child: const SizedBox.expand(),
              ),
            ),
          ),
      ],
    ),
  );
}

class _WheelIntent extends Intent {
  const _WheelIntent({this.aside = 0, this.turn = 0});

  final int aside;
  final int turn;
}
