import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';

/// Cuts [child] at [height] and offers to show the rest. Something of which only
/// two or three lines would be missing is shown at once.
class Clamp extends StatefulWidget {
  const Clamp({required this.child, required this.height, super.key});

  final Widget child;

  /// In logical pixels at the default text size.
  final double height;

  @override
  State<Clamp> createState() => _ClampState();
}

class _ClampState extends State<Clamp> {
  var _all = false;
  var _isCut = false;

  void _onCut(bool cut) {
    if (cut == _isCut) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && cut != _isCut) setState(() => _isCut = cut);
    }, debugLabel: 'Clamp.cut');
  }

  @override
  Widget build(BuildContext context) => _Clamp(
    height: MediaQuery.textScalerOf(context).scale(widget.height),
    all: _all,
    onCut: _onCut,
    children: [
      widget.child,
      // Nobody may reach the button with the keyboard while it is not there.
      ExcludeFocus(
        excluding: !_isCut,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: FlushStart(
            child: FcButton(
              label: _all
                  ? context.chatStrings.showLess
                  : context.chatStrings.showAll,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              tint: quietTint(context.colors),
              onPressed: () {
                FcTranscript.keepStill(context);
                setState(() => _all = !_all);
              },
            ),
          ),
        ),
      ),
    ],
  );
}

class _Clamp extends MultiChildRenderObjectWidget {
  const _Clamp({
    required this.height,
    required this.all,
    required this.onCut,
    required super.children,
  });

  final double height;
  final bool all;
  final ValueChanged<bool> onCut;

  @override
  _RenderClamp createRenderObject(BuildContext context) =>
      _RenderClamp(height, all, onCut);

  @override
  void updateRenderObject(BuildContext context, _RenderClamp renderObject) =>
      renderObject
        ..limit = height
        ..all = all
        ..onCut = onCut;
}

class _ClampData extends ContainerBoxParentData<RenderBox> {}

class _RenderClamp extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ClampData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ClampData> {
  _RenderClamp(this._limit, this._all, this.onCut);

  double _limit;
  set limit(double value) {
    if (_limit == value) return;
    _limit = value;
    markNeedsLayout();
  }

  bool _all;
  set all(bool value) {
    if (_all == value) return;
    _all = value;
    markNeedsLayout();
  }

  ValueChanged<bool> onCut;

  var _tooHigh = false;
  final _clip = LayerHandle<ClipRectLayer>();

  RenderBox get _content => firstChild!;
  RenderBox get _button => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ClampData) child.parentData = _ClampData();
  }

  @override
  void performLayout() {
    final inner = constraints.loosen().copyWith(maxHeight: double.infinity);
    _content.layout(inner, parentUsesSize: true);
    _button.layout(
      BoxConstraints(maxWidth: constraints.maxWidth),
      parentUsesSize: true,
    );
    _tooHigh = _content.size.height > _limit * 1.35;
    final shown = _tooHigh && !_all ? _limit : _content.size.height;
    (_button.parentData! as _ClampData).offset = Offset(0, shown);
    size = constraints.constrain(
      Size(
        math.max(_content.size.width, _tooHigh ? _button.size.width : 0),
        shown + (_tooHigh ? _button.size.height : 0),
      ),
    );
    onCut(_tooHigh);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_tooHigh) {
      context.paintChild(_content, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero &
          Size(size.width, (_button.parentData! as _ClampData).offset.dy),
      (context, offset) => context.paintChild(_content, offset),
      oldLayer: _clip.layer,
    );
    context.paintChild(
      _button,
      offset + (_button.parentData! as _ClampData).offset,
    );
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_content);
    if (_tooHigh) visitor(_button);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (!_tooHigh) return _content.hitTest(result, position: position);
    final offset = (_button.parentData! as _ClampData).offset;
    if (position.dy < offset.dy) {
      return _content.hitTest(result, position: position);
    }
    return result.addWithPaintOffset(
      offset: offset,
      position: position,
      hitTest: (result, position) =>
          _button.hitTest(result, position: position),
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
