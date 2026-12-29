import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'bar_item.dart';

/// What the pages of a shell and its bar tell each other.
final class ShellController {
  /// Fires when the destination on the screen was chosen again. Its page scrolls
  /// to the top.
  final reselected = _Signal();

  final cover = TabCover();

  final action = RailAction();

  void dispose() {
    reselected.dispose();
    cover.dispose();
    action.dispose();
  }
}

/// The main action of the list that is on the screen. The rail of Android has the
/// place for it: two floating buttons would be next to each other otherwise, and
/// the one of the list would lie on its last row.
class RailAction extends ChangeNotifier implements ValueListenable<FcBarItem?> {
  Object? _owner;
  FcBarItem? _value;
  FcBarItem? _told;
  bool _scheduled = false;
  bool _disposed = false;

  @override
  FcBarItem? get value => _value;

  /// Safe to call while widgets are built. Null takes back what [owner] offered.
  void offer(Object owner, FcBarItem? item) {
    if (item == null && _owner != owner) return;
    _owner = item == null ? null : owner;
    _value = item;
    if (_scheduled || _looksLike(_told, item)) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed || _looksLike(_told, _value)) return;
      _told = _value;
      notifyListeners();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// A page makes a new item each time it is built. The button asks for the
  /// callback when it is tapped, so only what can be seen counts.
  static bool _looksLike(FcBarItem? a, FcBarItem? b) =>
      a?.id == b?.id &&
      a?.label == b?.label &&
      a?.icon == b?.icon &&
      (a?.onPressed == null) == (b?.onPressed == null) &&
      (a?.menu.isEmpty ?? true) == (b?.menu.isEmpty ?? true);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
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
    this.takesAction = false,
    super.key,
  });

  final ShellController controller;

  /// The insets of the window without the bar of the shell, for pages that cover
  /// it.
  final MediaQueryData outer;

  /// Whether the shell has a place for [ShellController.action].
  final bool takesAction;

  static ShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellScope>();

  @override
  bool updateShouldNotify(ShellScope oldWidget) =>
      controller != oldWidget.controller ||
      outer != oldWidget.outer ||
      takesAction != oldWidget.takesAction;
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
      _cover.removeListener(_onMoved);
      value.addListener(_onMoved);
    }
    _cover = value;
    _onMoved();
  }

  double get _shift => size.height * _cover.value;

  void _onMoved() {
    markNeedsPaint();
    // Otherwise a screen reader finds the tabs where they were when they came
    // back into its reach, which is in the middle of their way.
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _cover.addListener(_onMoved);
  }

  @override
  void detach() {
    _cover.removeListener(_onMoved);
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
