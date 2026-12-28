import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoRouteTransitionMixin;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show MaterialRouteTransitionMixin;

import '../foundation/theme.dart';
import 'native/system_scope.dart';

/// A page of the router with the transition and the back gesture of the
/// platform. A [fullscreenDialog] comes from below on iOS.
Page<T> fcPage<T>({
  required Widget child,
  LocalKey? key,
  String? name,
  Object? arguments,
  bool fullscreenDialog = false,
}) => _FcRoutePage<T>(
  key: key,
  name: name,
  arguments: arguments,
  fullscreenDialog: fullscreenDialog,
  child: child,
);

class _FcRoutePage<T> extends Page<T> {
  const _FcRoutePage({
    required this.child,
    required this.fullscreenDialog,
    super.key,
    super.name,
    super.arguments,
  });

  final Widget child;
  final bool fullscreenDialog;

  @override
  Route<T> createRoute(BuildContext context) =>
      context.fc.isApple ? _AppleRoute<T>(this) : _MaterialRoute<T>(this);
}

/// Follows the back gesture of Android, through the default transition of the
/// theme.
class _MaterialRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T> {
  _MaterialRoute(_FcRoutePage<T> page)
    : super(settings: page, fullscreenDialog: page.fullscreenDialog);

  _FcRoutePage<T> get _page => settings as _FcRoutePage<T>;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => true;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  /// The transition moves a picture of the page, which is cheaper. While the
  /// keyboard comes or is there, the page has to be there itself: its field would
  /// hold still below the keyboard and jump up at the end.
  @override
  bool get allowSnapshotting {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    return (view?.viewInsets.bottom ?? 0) == 0;
  }
}

class _AppleRoute<T> extends PageRoute<T>
    with CupertinoRouteTransitionMixin<T> {
  _AppleRoute(_FcRoutePage<T> page)
    : super(settings: page, fullscreenDialog: page.fullscreenDialog);

  _FcRoutePage<T> get _page => settings as _FcRoutePage<T>;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  String? get title => null;

  @override
  bool get maintainState => true;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!SystemScope.settingsOf(context).crossFade) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    // Prefer Cross-Fade Transitions. The page keeps its swipe back, which then
    // fades it out under the finger.
    return FadeTransition(
      opacity: animation,
      child: CupertinoRouteTransitionMixin.buildPageTransitions<T>(
        this,
        context,
        kAlwaysCompleteAnimation,
        kAlwaysDismissedAnimation,
        child,
      ),
    );
  }
}
