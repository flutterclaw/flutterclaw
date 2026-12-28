import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../focus_order.dart';
import '../strings.dart';

/// What somebody misses who has a keyboard and no finger, found by going through what
/// is on the screen with the Tab key.
extension FcKeys on WidgetTester {
  /// Controls that Tab does not reach, and controls that look the same when it did.
  /// Each is a sentence for the person who repairs it.
  Future<List<String>> findKeyGaps({int most = 80}) async {
    // Several controls may have the same name.
    final reached = <String, Set<FocusNode>>{};
    final met = <String, int>{};
    final strings = element(find.byType(Navigator).first).strings;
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
      // The cursor shows a field.
      if (isField || await _hasHighlight(place)) continue;
      doubtful[node] = here.firstOrNull?.name ?? _whereIs(node);
    }
    final unseen = [
      for (final MapEntry(key: node, value: name) in doubtful.entries)
        if (node.context != null && !await _isMarked(node)) name,
    ];
    return [
      for (final MapEntry(key: name, value: count) in met.entries)
        if (count > (reached[name]?.length ?? 0)) 'Not reached: “$name”',
      for (final name in unseen) 'Focus not seen: “$name”',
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
    final focus = FocusManager.instance;
    final strategy = focus.highlightStrategy;
    final seen = await _picture();
    focus.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    await pumpAndSettle();
    final unseen = await _picture();
    focus.highlightStrategy = strategy;
    await pumpAndSettle();
    return !seen.isSame(unseen, place);
  }

  /// Whether [node] looks different without the focus. For marks that stay when a
  /// finger is used. The next step would begin somewhere else after this.
  Future<bool> _isMarked(FocusNode node) async {
    FcFocusOrder.move(node);
    await pumpAndSettle();
    final place = node.rect;
    final seen = await _picture();
    node.unfocus();
    await pumpAndSettle();
    return !seen.isSame(await _picture(), place);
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

typedef _Control = ({String name, Rect place, bool isOneOfSeveral});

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
