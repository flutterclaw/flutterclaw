import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// What somebody misses who has a keyboard and no finger, found by going through what
/// is on the screen with the Tab key.
extension FcKeys on WidgetTester {
  /// Controls that Tab does not reach, and controls that look the same when it did.
  /// Each is a sentence for the person who repairs it.
  Future<List<String>> findKeyGaps({int most = 80}) async {
    final reached = <String>{};
    final unseen = <String>{};
    ({FocusNode node, Rect place, String name, _Picture picture})? before;
    for (var step = 0; step < most; step++) {
      await sendKeyEvent(LogicalKeyboardKey.tab);
      await pumpAndSettle();
      final picture = await _picture();
      // The focus has moved on: what had it looks different now, or nobody saw it.
      final node = FocusManager.instance.primaryFocus;
      if (before != null &&
          node != before.node &&
          picture.isSame(before.picture, before.place)) {
        unseen.add(before.name);
      }
      before = null;
      final box = node?.context?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || node is FocusScopeNode) continue;
      final place = node!.rect.inflate(1);
      final isField = testTextInput.isVisible;
      final here = [
        for (final MapEntry(key: name, value: target) in _controls().entries)
          if (place.contains(target.center) ||
              // A field is larger than the line in it.
              isField && target.contains(place.center))
            name,
      ];
      reached.addAll(here);
      before = (
        node: node,
        place: place,
        name: here.firstOrNull ?? _whereIs(node),
        picture: picture,
      );
    }
    return [
      for (final name in _controls().keys)
        if (!reached.contains(name)) 'Not reached: “$name”',
      for (final name in unseen) 'Focus not seen: “$name”',
    ];
  }

  /// Where to look for what has no name.
  static String _whereIs(FocusNode node) =>
      '${node.rect} ${(node.context! as Element).debugGetCreatorChain(12)}';

  /// What is whole on the screen and does something, by its name.
  Map<String, Rect> _controls() {
    final found = <String, Rect>{};
    final screen = Offset.zero & view.physicalSize;
    void visit(SemanticsNode node, Matrix4 to) {
      final here = to.clone();
      if (node.transform case final own?) here.multiply(own);
      final data = node.getSemanticsData();
      final rect = MatrixUtils.transformRect(here, node.rect);
      if (!node.isMergedIntoParent &&
          !node.isInvisible &&
          _actions.any(data.hasAction) &&
          screen.contains(rect.topLeft) &&
          screen.contains(rect.bottomRight)) {
        final name = data.label.isEmpty ? data.tooltip : data.label;
        // A field adds its hint once it has the focus.
        found[name.split('\n').first] = Rect.fromPoints(
          rect.topLeft / view.devicePixelRatio,
          rect.bottomRight / view.devicePixelRatio,
        );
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
      final image = await stage.toImage();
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

final class _Picture {
  const _Picture(this._pixels, this._width, this._height);

  final ByteData _pixels;
  final int _width;
  final int _height;

  /// Whether [other] has the same pixels in [place] and close around it, where the
  /// ring of the focus is.
  bool isSame(_Picture other, Rect place) {
    final area = place.inflate(4);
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
}
