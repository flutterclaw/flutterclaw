import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../foundation/theme.dart';
import '../focus_order.dart';
import '../strings.dart';
import 'repaint.dart';

/// What somebody misses who has a keyboard and no finger, found by going through what
/// is on the screen with the Tab key.
extension FcKeys on WidgetTester {
  /// Controls that Tab does not reach, and controls that look the same when it did.
  /// On Android the mark also has to go around the whole control, to differ from
  /// what is next to it by 3:1, and to be gone after a touch. Each is a sentence for
  /// the person who repairs it.
  Future<List<String>> findKeyGaps({int most = 80}) async {
    // Tests draw shadows as black shapes unless they are told otherwise.
    debugDisableShadows = false;
    _repaint();
    try {
      return await _keyGaps(most);
    } finally {
      debugDisableShadows = true;
      _repaint();
    }
  }

  void _repaint() => binding.renderViews.forEach(repaintAll);

  Future<List<String>> _keyGaps(int most) async {
    // Several controls may have the same name.
    final reached = <String, Set<FocusNode>>{};
    final met = <String, int>{};
    final app = element(find.byType(Navigator).first);
    final strings = app.strings;
    final isApple = app.fc.isApple;
    final weak = <String>{};
    final doubtful = <FocusNode, String>{};
    for (var step = 0; step < most; step++) {
      await sendKeyEvent(LogicalKeyboardKey.tab);
      await pumpAndSettle();
      final node = FocusManager.instance.primaryFocus;
      // What is only there while somebody writes ends the writing.
      final isField = testTextInput.isVisible;
      final counts = <String, int>{};
      for (final control in _controls()) {
        // The keys have a combination for the first, and pass all messages on their
        // way to the second, which is gone when they arrive.
        if (isField ||
            control.name == strings.refresh ||
            control.name == strings.toLatest) {
          continue;
        }
        counts.update(control.name, (count) => count + 1, ifAbsent: () => 1);
      }
      for (final MapEntry(key: name, value: count) in counts.entries) {
        met[name] = math.max(count, met[name] ?? 0);
      }
      final box = node?.context?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || node is FocusScopeNode) continue;
      final place = node!.rect.inflate(1);
      final here = _under(place, isField: isField);
      for (final control in here) {
        (reached[control.name] ??= {}).add(node);
      }
      if (!isApple) {
        final name = here.firstOrNull?.name ?? _whereIs(node);
        switch (await _faultOfMark(
          place,
          isField: isField,
          // Above the mark of a slider is its value.
          reach: here.any((one) => one.isSlider) ? 3 : 6,
        )) {
          case null:
            break;
          // Its own line around it stays while a finger is used.
          case _ when isField:
            doubtful[node] = name;
          case final fault:
            weak.add('$fault: “$name”');
        }
        continue;
      }
      // The cursor shows a field.
      if (isField || await _hasHighlight(place)) continue;
      doubtful[node] = here.firstOrNull?.name ?? _whereIs(node);
    }
    final last = FocusManager.instance.primaryFocus;
    final unseen = [
      for (final MapEntry(key: node, value: name) in doubtful.entries)
        if (node.context != null && !await _isMarked(node, isApple: isApple))
          name,
    ];
    // The next key acts on what the last one reached.
    if (doubtful.isNotEmpty && last?.context != null) {
      last!.requestFocus();
      await pumpAndSettle();
    }
    return [
      for (final MapEntry(key: name, value: count) in met.entries)
        if (count > (reached[name]?.length ?? 0)) 'Not reached: “$name”',
      for (final name in unseen) 'Focus not seen: “$name”',
      ...weak,
    ];
  }

  /// What the keys act on when the focus is in [place].
  List<_Control> _under(Rect place, {required bool isField}) {
    final inside = [
      for (final control in _controls())
        if (place.contains(control.place.center) ||
            // A field is larger than the line in it.
            isField && control.place.contains(place.center))
          control,
    ];
    if (inside.length < 2) return inside;
    double share(_Control control) {
      final both = control.place.intersect(place);
      return both.width *
          both.height /
          (math.max(control.place.width, place.width) *
              math.max(control.place.height, place.height));
    }

    inside.sort((one, other) => share(other).compareTo(share(one)));
    return [
      // A card with the focus does not have it for the buttons in it.
      inside.first,
      // Arrows choose between them.
      for (final control in inside.skip(1))
        if (control.isOneOfSeveral) control,
    ];
  }

  /// Whether what has the focus looks different while a finger is used, which hides
  /// the highlight. Pictures from before and after another step would also differ by
  /// what has scrolled.
  Future<bool> _hasHighlight(Rect place) async {
    final (seen, unseen) = await _withAndWithoutHighlight();
    return !seen.isSame(unseen, place);
  }

  /// What is wrong with the mark in [place], or null.
  Future<String?> _faultOfMark(
    Rect place, {
    required bool isField,
    required double reach,
  }) async {
    final (seen, unseen) = await _withAndWithoutHighlight();
    final area = place.inflate(isField ? _aroundText : reach);
    if (seen.isSame(unseen, area)) return 'Focus not seen';
    return seen.hasMark(unseen, area) ? null : 'Focus hardly seen';
  }

  Future<(_Picture, _Picture)> _withAndWithoutHighlight() async {
    final focus = FocusManager.instance;
    final strategy = focus.highlightStrategy;
    final seen = await _picture();
    focus.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    await pumpAndSettle();
    final unseen = await _picture();
    focus.highlightStrategy = strategy;
    await pumpAndSettle();
    return (seen, unseen);
  }

  /// How far the edge of a field can be from the line in it.
  static const double _aroundText = 80;

  /// Whether [node] looks different without the focus. For marks that stay when a
  /// finger is used. The next step would begin somewhere else after this.
  Future<bool> _isMarked(FocusNode node, {required bool isApple}) async {
    FcFocusOrder.move(node);
    await pumpAndSettle();
    final place = node.rect;
    final seen = await _picture();
    node.unfocus();
    await pumpAndSettle();
    final unseen = await _picture();
    return isApple
        ? !seen.isSame(unseen, place)
        : seen.hasMark(unseen, place.inflate(_aroundText));
  }

  /// Where to look for what has no name.
  static String _whereIs(FocusNode node) =>
      '${node.rect} ${(node.context! as Element).debugGetCreatorChain(12)}';

  /// What is whole on the screen and does something.
  List<_Control> _controls() {
    final found = <_Control>[];
    final screen = Offset.zero & view.physicalSize;
    void visit(SemanticsNode node, Matrix4 to) {
      final here = to.clone();
      if (node.transform case final own?) here.multiply(own);
      final data = node.getSemanticsData();
      final rect = MatrixUtils.transformRect(here, node.rect);
      if (!node.isMergedIntoParent &&
          !node.isInvisible &&
          _actions.any(data.hasAction) &&
          screen.expandToInclude(rect) == screen) {
        final name = data.label.isEmpty ? data.tooltip : data.label;
        found.add((
          // A field adds its hint once it has the focus.
          name: name.split('\n').first,
          place: Rect.fromPoints(
            rect.topLeft / view.devicePixelRatio,
            rect.bottomRight / view.devicePixelRatio,
          ),
          isSlider: data.hasAction(SemanticsAction.increase),
          isOneOfSeveral: data.flagsCollection.isInMutuallyExclusiveGroup,
        ));
      }
      node.visitChildren((child) {
        visit(child, here);
        return true;
      });
    }

    for (final view in binding.renderViews) {
      if (view.owner?.semanticsOwner?.rootSemanticsNode case final root?) {
        visit(root, Matrix4.identity());
      }
    }
    return found;
  }

  static const _actions = [
    SemanticsAction.tap,
    SemanticsAction.increase,
    SemanticsAction.decrease,
  ];

  Future<_Picture> _picture() async {
    final stage = renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey(#fcStage)),
    );
    late final _Picture picture;
    await runAsync(() async {
      final image = await stage.toImage(pixelRatio: _Picture.ratio);
      picture = _Picture(
        (await image.toByteData())!,
        image.width,
        image.height,
      );
      image.dispose();
    });
    return picture;
  }
}

typedef _Control = ({
  String name,
  Rect place,
  bool isSlider,
  bool isOneOfSeveral,
});

final class _Picture {
  const _Picture(this._pixels, this._width, this._height);

  /// Enough that a line which begins between two points still has pixels of its own.
  static const double ratio = 2;

  final ByteData _pixels;
  final int _width;
  final int _height;

  /// Whether [other] has the same pixels in [place] and close around it, where the
  /// ring of the focus is.
  bool isSame(_Picture other, Rect place) {
    final area = _pixelsOf(place.inflate(4));
    final right = math.min(_width, area.right.ceil());
    final bottom = math.min(_height, area.bottom.ceil());
    for (var y = math.max(0, area.top.floor()); y < bottom; y++) {
      for (var x = math.max(0, area.left.floor()); x < right; x++) {
        final at = (y * _width + x) * 4;
        if (_pixels.getUint32(at) != other._pixels.getUint32(at)) return false;
      }
    }
    return true;
  }

  static Rect _pixelsOf(Rect place) =>
      Rect.fromPoints(place.topLeft * ratio, place.bottomRight * ratio);

  /// Whether this has a line around what is in [place] that [without] does not have:
  /// closed on all four sides, 2 dp thick, and 3:1 against what was there and
  /// against what is next to it on the side of the control.
  bool hasMark(_Picture without, Rect place) {
    final area = _pixelsOf(place)
        .intersect(Rect.fromLTRB(0, 0, _width + 0.0, _height + 0.0));
    bool isLine(int x, int y) =>
        contrast(_light(x, y), without._light(x, y)) >= 3;
    var (left, top, right, bottom) = (_width, _height, -1, -1);
    for (var y = area.top.floor(); y < area.bottom.floor(); y++) {
      for (var x = area.left.floor(); x < area.right.floor(); x++) {
        if (!isLine(x, y)) continue;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
      }
    }
    if (right - left < 8 * ratio || bottom - top < 8 * ratio) return false;

    /// Goes from a pixel at a side of the line towards the inside.
    bool isLineFrom(int x, int y, int dx, int dy) {
      const farthest = 4 * ratio;
      var step = 0;
      while (!isLine(x + step * dx, y + step * dy)) {
        if (++step > farthest) return false;
      }
      final first = step;
      while (step - first <= farthest && isLine(x + step * dx, y + step * dy)) {
        step++;
      }
      if (step - first < 2 * ratio) return false;
      final middle = (first + step) ~/ 2;
      final line = _light(x + middle * dx, y + middle * dy);
      // The gap has something of both colors at its edges, and can lie in the shadow
      // of the control.
      return [for (var at = step; at <= step + 2 * ratio; at++) at]
          .any((at) => contrast(line, _light(x + at * dx, y + at * dy)) >= 3);
    }

    /// Something that floats above may cover the line in one of three places.
    bool isClosed(bool Function(double share) isLineAt) =>
        const [0.3, 0.5, 0.7].where(isLineAt).length >= 2;
    int acrossAt(double share) => (left + (right - left) * share).round();
    int downAt(double share) => (top + (bottom - top) * share).round();
    return isClosed((at) => isLineFrom(left, downAt(at), 1, 0)) &&
        isClosed((at) => isLineFrom(right, downAt(at), -1, 0)) &&
        isClosed((at) => isLineFrom(acrossAt(at), top, 0, 1)) &&
        isClosed((at) => isLineFrom(acrossAt(at), bottom, 0, -1));
  }

  double _light(int x, int y) {
    final at = (y * _width + x) * 4;
    return Color.fromARGB(
      255,
      _pixels.getUint8(at),
      _pixels.getUint8(at + 1),
      _pixels.getUint8(at + 2),
    ).computeLuminance();
  }

  static double contrast(double one, double other) =>
      (math.max(one, other) + 0.05) / (math.min(one, other) + 0.05);
}
