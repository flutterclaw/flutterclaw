import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'place.dart';

export 'place.dart';

/// Knows where the user is, and takes them somewhere else.
///
/// Pages use [PageLinks]: `context.open(...)`, `context.cover(...)`. Whoever acts
/// without a page, such as a tapped notification, calls the methods here.
final class AppNavigator extends RouterDelegate<Object> with ChangeNotifier {
  AppNavigator({
    required this.home,
    required this.buildCover,
    this._place = const Place(),
  });

  /// The destinations, below all covers.
  final WidgetBuilder home;

  /// [index] is the position in [Place.covers].
  final Widget Function(BuildContext context, Cover cover, int index)
  buildCover;

  final _navigator = GlobalKey<NavigatorState>();
  final Map<Spot, Spot> _firstNames = {};

  /// What [standIn] has opened, by the list beside it. Nobody has asked for it.
  final Map<Standing, Spot> _standIns = {};
  Place _place;

  Place get place => _place;
  set place(Place next) {
    if (next == _place) return;
    _place = next;
    _standIns.removeWhere((list, spot) => next.openedFrom(list) != spot);
    notifyListeners();
  }

  /// For pages that do not belong to any [place], such as one an agent shows.
  /// Null while the app has no window.
  NavigatorState? get state => _navigator.currentState;

  static AppNavigator of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<NavigatorScope>()!.notifier!;

  /// Like [of], and [context] is built again when the user goes somewhere.
  static AppNavigator watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NavigatorScope>()!.notifier!;

  void select(Destination destination) => place = place.at(destination);

  /// Shows [trail] in [destination], and nothing over it: also no sheet, menu or
  /// alert that was open when a notification was tapped.
  void go(Destination destination, [List<Spot> trail = const []]) {
    unawaited(FcNativeDialogs.close());
    state?.popUntil((route) => route.isFirst);
    _standIns.remove(Standing.inDestination(destination, 0));
    place = place.uncovered().at(destination, trail);
  }

  /// Like [go], for everything that [next] shows at its destination. What is open
  /// in other destinations stays.
  void show(Place next) {
    go(next.destination, next.trailOf(next.destination));
    next.covers.forEach(cover);
  }

  /// Shows [cover] over everything. A second one of the same kind takes the
  /// place of the first.
  void cover(Cover cover) {
    final at = place.covers.indexWhere((other) => other.name == cover.name);
    place = (at < 0 ? place : place.uncovered(at)).covered(cover);
  }

  /// Opens [spot] beside the list at [from], where nothing was chosen yet.
  void standIn(Spot spot, {required Standing from}) {
    if (place.openedFrom(from) != null) return;
    _standIns[from] = spot;
    place = place.opened(spot, from: from);
  }

  /// The user has begun something in [spot], so it stays like one they have chosen.
  void keep(Spot spot) => _standIns.removeWhere((_, other) => other == spot);

  /// [place] without what only stands beside a list. It is what a window with one
  /// pane shows, and what the app comes back with.
  Place get chosenPlace {
    var chosen = place;
    for (final list in _standIns.keys) {
      // Unless it has led the user to another page.
      if (place.openedFrom(list.next) == null) {
        chosen = chosen.closed(list.next);
      }
    }
    return chosen;
  }

  /// The page at [from] is now called [to]. It stays as it is.
  void rename(Spot from, Spot to) {
    if (from == to) return;
    _firstNames[to] = _firstNames.remove(from) ?? from;
    place = place.renamed(from, to);
  }

  /// Tells the pages of a trail apart. Survives [rename].
  LocalKey keyOf(Spot spot) => ValueKey(_firstNames[spot] ?? spot);

  /// Closes the cover on top.
  void uncover() {
    if (place.covers.isNotEmpty) {
      place = place.uncovered(place.covers.length - 1);
    }
  }

  void _onRemoved(Page<Object?> page) {
    // Also called for covers that were taken away here.
    final last = place.covers.length - 1;
    if (page.key == ValueKey(last)) place = place.uncovered(last);
  }

  @override
  Future<bool> popRoute() async =>
      await _navigator.currentState?.maybePop() ?? false;

  /// Links reach the app in another way, see lib/boot/launch.
  @override
  Future<void> setNewRoutePath(Object configuration) async {}

  @override
  Widget build(BuildContext context) {
    // The strip of a talk is outside of the pages. A keyboard gets there after the
    // last thing of a page, through this scope that the framework puts around them.
    FocusScope.of(context).traversalEdgeBehavior =
        TraversalEdgeBehavior.parentScope;
    return _pages();
  }

  Widget _pages() => NavigatorScope(
    notifier: this,
    child: Navigator(
      key: _navigator,
      onDidRemovePage: _onRemoved,
      routeTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
      pages: [
        fcPage(
          key: const ValueKey('home'),
          child: FcUnheard(
            isUnheard: place.covers.isNotEmpty,
            child: _InWindow(child: Builder(builder: home)),
          ),
        ),
        for (final (index, cover) in place.covers.indexed)
          fcPage(
            key: ValueKey(index),
            fullscreenDialog: true,
            child: FcUnheard(
              isUnheard: index < place.covers.length - 1,
              child: _InWindow(
                child: _CoverPage(
                  key: ValueKey(cover.name),
                  cover: cover,
                  index: index,
                  builder: buildCover,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// As large as the window. A page that another one covers hears of a new size of
/// the window at once, but gets the room only when it is seen again. Until then it
/// would arrange a wide window in the width of a narrow one.
class _InWindow extends StatelessWidget {
  const _InWindow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: size.width,
      maxWidth: size.width,
      minHeight: size.height,
      maxHeight: size.height,
      child: child,
    );
  }
}

class _CoverPage extends StatelessWidget {
  const _CoverPage({
    required this.cover,
    required this.index,
    required this.builder,
    super.key,
  });

  final Cover cover;
  final int index;
  final Widget Function(BuildContext context, Cover cover, int index) builder;

  @override
  Widget build(BuildContext context) => StandingScope(
    standing: Standing.inCover(index, 0),
    child: Builder(builder: (context) => builder(context, cover, index)),
  );
}

class NavigatorScope extends InheritedNotifier<AppNavigator> {
  const NavigatorScope({
    required AppNavigator super.notifier,
    required super.child,
    super.key,
  });
}

/// Tells the widgets of a page where the page stands.
class StandingScope extends InheritedWidget {
  const StandingScope({
    required this.standing,
    required super.child,
    super.key,
  });

  final Standing standing;

  /// A sheet or a dialog lies above all pages, so what it opens does too.
  static Standing of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StandingScope>()?.standing ??
      AppNavigator.of(context).place.top;

  /// The same for use outside of a build.
  static Standing read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StandingScope>()?.standing ??
      AppNavigator.of(context).place.top;

  @override
  bool updateShouldNotify(StandingScope oldWidget) =>
      standing != oldWidget.standing;
}

/// How pages lead to other pages.
extension PageLinks on BuildContext {
  /// Opens [spot] from this page. What was opened from here before is replaced:
  /// a list next to its detail shows another one, a detail opens on top.
  void open(Spot spot) {
    final navigator = AppNavigator.of(this);
    final from = StandingScope.read(this);
    navigator._standIns.remove(from);
    navigator.place = navigator.place.opened(spot, from: from);
  }

  /// Shows [cover] over everything.
  void cover(Cover cover) => AppNavigator.of(this).cover(cover);

  /// Closes this page and what was opened from it, for example after what it
  /// shows was deleted.
  void leave() {
    final navigator = AppNavigator.of(this);
    navigator.place = navigator.place.closed(StandingScope.read(this));
  }

  /// Whether [spot] was opened from this page and stands next to it. A list marks
  /// its row then.
  bool showsBeside(Spot spot) => shownBeside == spot;

  /// What was opened from this page and stands next to it.
  Spot? get shownBeside => FcPanes.isSplit(this)
      ? AppNavigator.watch(this).place.openedFrom(StandingScope.of(this))
      : null;
}
