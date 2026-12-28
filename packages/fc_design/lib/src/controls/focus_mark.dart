import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InkResponse, Material, MaterialType;

import '../foundation/theme.dart';
import 'pressable.dart';

/// The outline of Material around what the keys act on.
abstract final class MaterialOutline {
  static const double width = 3;

  /// Between the control and the outline.
  static const double gap = 2;

  /// For what fills a list or a menu to its edges: the outline lies on the control.
  static const double inside = -width;

  /// The side that [OutlinedBorder] draws at a distance of [gap] around itself.
  static BorderSide side(Color color, {double gap = gap}) =>
      BorderSide(color: color, width: width, strokeAlign: 1 + 2 * gap / width);

  static void paint(
    Canvas canvas,
    Rect place,
    ShapeBorder shape, {
    required Color color,
    double gap = gap,
    TextDirection? direction,
  }) {
    final outline = shape is OutlinedBorder
        ? shape
        : const RoundedRectangleBorder();
    outline
        .copyWith(side: side(color, gap: gap))
        .paint(canvas, place, textDirection: direction);
  }
}

/// [MaterialOutline] on a picture, with ground instead of the gap.
class OutlineOnPicture extends CustomPainter {
  const OutlineOnPicture({
    required this.shape,
    required this.color,
    required this.ground,
  });

  final OutlinedBorder shape;
  final Color color;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    const both = MaterialOutline.width + MaterialOutline.gap;
    shape
        .copyWith(
          side: BorderSide(
            color: ground,
            width: both,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        )
        .paint(canvas, Offset.zero & size);
    MaterialOutline.paint(
      canvas,
      Offset.zero & size,
      shape,
      color: color,
      gap: MaterialOutline.inside,
    );
  }

  @override
  bool shouldRepaint(OutlineOnPicture old) =>
      old.shape != shape || old.color != color || old.ground != ground;
}

/// Draws [MaterialOutline] on Android around the control in [child] that has the
/// focus, while somebody uses keys and not a finger. It takes no room.
///
/// Place and shape are those of the ink of the control, wherever it is in [child].
/// Each control needs one of these, because it is drawn above its neighbors and has
/// to stay below the bars. One inside of another draws for what is in it. On iOS
/// there is only [child]: see [FocusRing].
class FocusMark extends StatefulWidget {
  const FocusMark({
    required this.child,
    this.shape,
    this.gap = MaterialOutline.gap,
    this.color,
    this.isWhole = false,
    this.placesOf,
    this.followsScrolling = false,
    super.key,
  });

  final Widget child;

  /// For a control without ink, or whose ink is cut by something else.
  final OutlinedBorder? shape;
  final double gap;

  /// On a ground where that of the theme would not be seen.
  final Color? color;

  /// Around [child] and not only around the part of it that has the focus.
  final bool isWhole;

  /// What is seen of the box that has the focus, if that is not all of it.
  final List<Rect> Function(RenderBox box)? placesOf;

  /// For controls that scroll inside of [child], which does not draw it again.
  final bool followsScrolling;

  @override
  State<FocusMark> createState() => _FocusMarkState();
}

class _FocusMarkState extends State<FocusMark> {
  final _box = GlobalKey();

  @override
  void initState() {
    super.initState();
    _Watch.instance.add(this);
  }

  @override
  void dispose() {
    _Watch.instance.remove(this);
    super.dispose();
  }

  void repaint() => _box.currentContext?.findRenderObject()?.markNeedsPaint();

  @override
  Widget build(BuildContext context) {
    if (context.fc.isApple) return widget.child;
    final outlined = _Outlined(
      key: _box,
      state: this,
      shape: widget.shape,
      gap: widget.gap,
      color: widget.color ?? context.colors.focus,
      direction: Directionality.of(context),
      child: widget.child,
    );
    if (!widget.followsScrolling) return outlined;
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (_) {
        if (_Watch.instance.shown == this) repaint();
        return false;
      },
      child: outlined,
    );
  }
}

/// Knows which mark is shown. One listener for all of them, and none while there is
/// no mark.
final class _Watch {
  static final instance = _Watch();

  final _marks = <_FocusMarkState>{};
  FocusManager? _manager;
  _FocusMarkState? shown;

  void add(_FocusMarkState mark) {
    _marks.add(mark);
    final manager = FocusManager.instance;
    if (identical(manager, _manager)) return;
    _stop();
    _manager = manager
      ..addListener(_update)
      ..addHighlightModeListener(_onMode);
  }

  void remove(_FocusMarkState mark) {
    _marks.remove(mark);
    if (shown == mark) shown = null;
    if (_marks.isEmpty) _stop();
  }

  void _stop() {
    _manager
      ?..removeListener(_update)
      ..removeHighlightModeListener(_onMode);
    _manager = null;
  }

  void _onMode(FocusHighlightMode _) => _update();

  void _update() {
    final manager = _manager!;
    final node = manager.primaryFocus;
    final context = node?.context;
    final next =
        manager.highlightMode == FocusHighlightMode.traditional &&
            node is! FocusScopeNode &&
            context != null &&
            context.mounted
        ? _markAround(context)
        : null;
    // Also from one control to another one below the same mark.
    shown?.repaint();
    shown = next;
    next?.repaint();
  }
}

/// The mark for what has the focus at [focused]. Null if that draws one itself.
_FocusMarkState? _markAround(BuildContext focused) {
  _FocusMarkState? found;
  // Text has its own node somewhere inside of a field.
  var isInPart = false;
  final isText = focused.findAncestorWidgetOfExactType<EditableText>() != null;
  focused.visitAncestorElements((element) {
    if (element.widget is Pressable) return false;
    if (element case StatefulElement(state: final _FocusMarkState mark)) {
      if (!mark.widget.isWhole || isText || !isInPart) found = mark;
      return false;
    }
    isInPart |= element.widget is Focus;
    return true;
  });
  return found;
}

class _Outlined extends SingleChildRenderObjectWidget {
  const _Outlined({
    required this.state,
    required this.shape,
    required this.gap,
    required this.color,
    required this.direction,
    required Widget super.child,
    super.key,
  });

  final _FocusMarkState state;
  final OutlinedBorder? shape;
  final double gap;
  final Color color;
  final TextDirection direction;

  @override
  _RenderOutlined createRenderObject(BuildContext context) =>
      _RenderOutlined(this);

  @override
  void updateRenderObject(BuildContext context, _RenderOutlined renderObject) =>
      renderObject.look = this;
}

class _RenderOutlined extends RenderProxyBox {
  _RenderOutlined(this._look);

  _Outlined _look;
  set look(_Outlined value) {
    final old = _look;
    _look = value;
    if (value.shape != old.shape ||
        value.gap != old.gap ||
        value.color != old.color ||
        value.direction != old.direction) {
      markNeedsPaint();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (_Watch.instance.shown != _look.state) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    // A control that has just gone still has the focus here, and allows no
    // lookups.
    final own = (focused as Element?)?.renderObject;
    if (focused == null || own == null || !own.attached) return;
    final box = _look.state.widget.isWhole ? this : own;
    if (box is! RenderBox || !box.hasSize) return;
    final ink = _look.shape == null ? _inkOf(focused, box) : null;
    if (ink == null && _look.shape == null) return;
    final places =
        _look.state.widget.placesOf?.call(box) ??
        [ink?.place ?? Offset.zero & box.size];
    final canvas = context.canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..transform(box.getTransformTo(this).storage);
    for (final place in places) {
      MaterialOutline.paint(
        canvas,
        place,
        _look.shape ?? ink!.shape,
        color: _look.color,
        gap: _look.gap,
        direction: _look.direction,
      );
    }
    canvas.restore();
  }

  /// Where the ink of the control around [focused] spreads. Ink without a shape of
  /// its own is cut by the surface below it.
  ({Rect place, ShapeBorder shape})? _inkOf(
    BuildContext focused,
    RenderBox box,
  ) {
    Rect? place;
    ShapeBorder? shape;
    focused.visitAncestorElements((element) {
      switch (element.widget) {
        case final InkResponse ink when place == null:
          place = ink.getRectCallback(box)?.call() ?? Offset.zero & box.size;
          shape =
              ink.customBorder ??
              switch (ink.borderRadius) {
                null => null,
                final radius => RoundedRectangleBorder(borderRadius: radius),
              };
        case final Material surface
            when surface.type != MaterialType.transparency &&
                (element.findRenderObject() as RenderBox?)?.size == box.size:
          shape =
              surface.shape ??
              switch (surface.borderRadius) {
                null => null,
                final radius => RoundedRectangleBorder(borderRadius: radius),
              };
          return false;
      }
      return shape == null && element.widget is! FocusMark;
    });
    return switch (place) {
      null => null,
      final place => (
        place: place,
        shape: shape ?? const RoundedRectangleBorder(),
      ),
    };
  }
}
