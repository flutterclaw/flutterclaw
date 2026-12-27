import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';
import '../route.dart';

/// Shows one widget as the first page of an app, for tests.
RouterConfig<Object> singlePageRouter(Widget home) => RouterConfig<Object>(
  routerDelegate: _SinglePageDelegate(home),
  backButtonDispatcher: RootBackButtonDispatcher(),
);

class _SinglePageDelegate extends RouterDelegate<Object>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<Object> {
  _SinglePageDelegate(this.home);

  final Widget home;

  @override
  final navigatorKey = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => Navigator(
    key: navigatorKey,
    onDidRemovePage: (_) {},
    pages: [fcPage(key: const ValueKey('home'), child: home)],
  );

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}

/// The time, the battery and the line at the bottom edge, so that a picture shows
/// how a screen sits between them.
class SystemEdgesStandIn extends StatelessWidget {
  const SystemEdgesStandIn({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final padding = MediaQuery.viewPaddingOf(context);
    final ink = fc.colors.text;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (padding.top > 0)
          Positioned(
            top: 0,
            left: fc.isApple && !wide ? 42 : 24,
            right: fc.isApple && !wide ? 32 : 24,
            height: padding.top,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '9:41',
                      textScaler: TextScaler.noScaling,
                      style: fc.type.callout.copyWith(
                        color: ink,
                        fontWeight: fc.isApple
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    Container(
                      width: 25,
                      height: 12,
                      decoration: ShapeDecoration(
                        color: ink,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(4)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (padding.bottom > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 8,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: fc.isApple ? 144 : 108,
                  height: fc.isApple ? 5 : 4,
                  decoration: ShapeDecoration(
                    color: ink,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
