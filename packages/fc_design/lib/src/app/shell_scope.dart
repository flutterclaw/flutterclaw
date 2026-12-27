import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// What the pages of a shell and its bar tell each other.
final class ShellController {
  /// Fires when the destination on the screen was chosen again. Its page scrolls
  /// to the top.
  final reselected = _Signal();

  final cover = TabCover();

  void dispose() {
    reselected.dispose();
    cover.dispose();
  }
}

class _Signal extends ChangeNotifier {
  void call() => notifyListeners();
}

/// How far pages have pushed the tab bar away: a chat has the screen for itself.
///
/// The bar follows the transition of the page, forward and under the finger on
/// the way back.
class TabCover extends ChangeNotifier implements ValueListenable<double> {
  final Map<Object, Animation<double>> _pages = {};

  /// Whether a page wants the bar gone, ahead of [value]. Settled, so it is safe
  /// to build with.
  ValueListenable<bool> get covered => _covered;
  final _covered = ValueNotifier(false);
  bool _scheduled = false;
  bool _disposed = false;

  /// From 0, the bar is there, to 1.
  @override
  double get value =>
      _pages.values.fold(0, (most, page) => math.max(most, page.value));

  bool get _wanted => _pages.values.any((page) => page.isForwardOrCompleted);

  /// [page] is the transition that shows the page of [owner].
  void add(Object owner, Animation<double> page) {
    if (_pages[owner] == page) return;
    remove(owner);
    _pages[owner] = page
      ..addListener(notifyListeners)
      ..addStatusListener(_onStatus);
    _changed();
  }

  void remove(Object owner) {
    final page = _pages.remove(owner);
    if (page == null) return;
    page
      ..removeListener(notifyListeners)
      ..removeStatusListener(_onStatus);
    _changed();
  }

  void _onStatus(AnimationStatus _) => _settle();

  void _changed() {
    if (_disposed) return;
    notifyListeners();
    _settle();
  }

  /// Pages come and go while widgets are built, when nobody may be told to
  /// rebuild.
  void _settle() {
    if (_scheduled || _disposed || _wanted == _covered.value) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _scheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (!_disposed) _covered.value = _wanted;
      });
    } else {
      _covered.value = _wanted;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final owner in _pages.keys.toList()) {
      remove(owner);
    }
    _covered.dispose();
    super.dispose();
  }
}

/// Gives the pages the controller of the shell around them.
class ShellScope extends InheritedWidget {
  const ShellScope({
    required this.controller,
    required this.outer,
    required super.child,
    super.key,
  });

  final ShellController controller;

  /// The insets of the window without the bar of the shell, for pages that cover
  /// it.
  final MediaQueryData outer;

  static ShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellScope>();

  @override
  bool updateShouldNotify(ShellScope oldWidget) =>
      controller != oldWidget.controller || outer != oldWidget.outer;
}

/// Moves the bar of the shell out of the window while a page covers it, without
/// building or laying out anything.
class CoveredBar extends StatelessWidget {
  const CoveredBar({required this.cover, required this.child, super.key});

  final TabCover cover;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: cover.covered,
    builder: (context, covered, child) => ExcludeSemantics(
      excluding: covered,
      child: ExcludeFocus(
        excluding: covered,
        child: IgnorePointer(ignoring: covered, child: child),
      ),
    ),
    child: _Slide(cover: cover, child: child),
  );
}

class _Slide extends SingleChildRenderObjectWidget {
  const _Slide({required this.cover, super.child});

  final TabCover cover;

  @override
  _RenderSlide createRenderObject(BuildContext context) => _RenderSlide(cover);

  @override
  void updateRenderObject(BuildContext context, _RenderSlide renderObject) =>
      renderObject.cover = cover;
}

class _RenderSlide extends RenderProxyBox {
  _RenderSlide(this._cover);

  TabCover _cover;
  set cover(TabCover value) {
    if (value == _cover) return;
    if (attached) {
      _cover.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _cover = value;
    markNeedsPaint();
  }

  double get _shift => size.height * _cover.value;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _cover.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _cover.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_cover.value < 1) super.paint(context, offset.translate(0, _shift));
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(0, _shift, 0, 1);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(0, _shift),
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );
}
