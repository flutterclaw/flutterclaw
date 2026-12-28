import 'package:flutter/widgets.dart';

import '../foundation/icons.dart';
import '../foundation/theme.dart';
import 'bar_item.dart';
import 'layout.dart';
import 'native/bar_payload.dart';
import 'native/chrome_spec.dart';
import 'native/native_chrome.dart';
import 'shell_apple.dart';
import 'shell_material.dart';
import 'shell_scope.dart';

/// One of the few places the app consists of.
@immutable
final class FcDestination {
  const FcDestination({
    required this.id,
    required this.label,
    required this.icon,
    this.badge = 0,
    this.badgeLabel,
    this.isSearch = false,
  });

  final String id;

  /// One word.
  final String label;
  final FcIcon icon;

  /// A count that waits for the user. 0 shows nothing.
  final int badge;

  /// What [badge] counts, for screen readers: "2 need you".
  final String? badgeLabel;

  /// The search of the app: a detached button at the end of the bar on iOS.
  final bool isSearch;
}

/// A task that goes on while the user looks around. Shown as the strip above the
/// tab bar on iOS and above the navigation bar on Android.
@immutable
final class FcAccessory {
  const FcAccessory({
    required this.title,
    required this.onTap,
    this.subtitle,
    this.icon,
    this.action,
  });

  final String title;
  final String? subtitle;
  final FcIcon? icon;
  final VoidCallback onTap;

  /// At the end of the strip: stop, pause.
  final FcBarItem? action;
}

/// Navigation of the app: a bar at the bottom, a rail or a sidebar, by the width
/// of the window. On iOS 26 and later the bars are the system's own.
///
/// [body] keeps its state, its scroll positions and the focus when the window
/// changes from one to the other.
class FcShell extends StatefulWidget {
  const FcShell({
    required this.destinations,
    required this.selected,
    required this.onSelect,
    required this.body,
    this.onReselect,
    this.accessory,
    this.sidebarHeader,
    this.sidebarFooter,
    super.key,
  });

  final List<FcDestination> destinations;

  /// The [FcDestination.id] that [body] shows.
  final String selected;
  final ValueChanged<String> onSelect;

  /// The selected destination was tapped again. Its page has already scrolled to
  /// the top; the app goes back to the first page of the destination.
  final ValueChanged<String>? onReselect;

  /// All destinations, of which the app shows one: an `IndexedStack`.
  final Widget body;

  final FcAccessory? accessory;

  /// Above the destinations when they are listed at the side: the main action. On
  /// Android a destination whose list has a main action of its own shows that one.
  final FcBarItem? sidebarHeader;

  /// Below the destinations when they are listed at the side: settings.
  final FcBarItem? sidebarFooter;

  @override
  State<FcShell> createState() => _FcShellState();
}

class _FcShellState extends State<FcShell> {
  final _body = GlobalKey();
  final _controller = ShellController();
  bool _sidebar = true;
  NativeChrome? _chrome;
  ChromeShellClaim? _claim;

  @override
  void initState() {
    super.initState();
    _controller.cover.covered.addListener(_onCovered);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chrome = context.fc.language == DesignLanguage.glass
        ? NativeChromeScope.maybeOf(context)
        : null;
    if (chrome == _chrome) return;
    _claim?.release();
    _chrome = chrome;
    _claim = chrome?.claimShell()
      ?..onTab = _select
      ..onItem = _onNativeItem
      ..onSidebar = _onSidebar
      ..onAccessory = () => widget.accessory?.onTap();
  }

  @override
  void dispose() {
    _claim?.release();
    _controller.dispose();
    super.dispose();
  }

  void _onCovered() {
    // Bars drawn here follow the transition by themselves.
    if (_claim != null) setState(() {});
  }

  void _onSidebar(bool shown) {
    if (shown != _sidebar) setState(() => _sidebar = shown);
  }

  void _select(String id) {
    if (id != widget.selected) return widget.onSelect(id);
    _controller.reselected();
    widget.onReselect?.call(id);
  }

  void _onNativeItem(String id, List<int> path) {
    final items = [
      widget.sidebarHeader,
      widget.sidebarFooter,
      widget.accessory?.action,
    ];
    for (final item in items) {
      if (item != null && item.id == id) return runBarItem(item, path);
    }
  }

  void _updateClaim(FcLayout layout, {required bool active}) => _claim?.update(
    ChromeShell(
      tabs: [
        for (final to in widget.destinations)
          ChromeTab(
            id: to.id,
            title: to.label,
            symbol: to.icon.sfSymbol,
            badge: to.badge,
            badgeLabel: to.badgeLabel,
            search: to.isSearch,
          ),
      ],
      selected: widget.selected,
      hidden:
          layout.navigation == FcNavigation.bar &&
          _controller.cover.covered.value,
      // Also while the user has closed it, or it could not be opened again.
      sidebar:
          FcNavigation.sidebar == _layout(context, sidebar: true).navigation,
      sidebarShown: _sidebar,
      header: widget.sidebarHeader?.toChrome(),
      footer: widget.sidebarFooter?.toChrome(),
      accessory: switch (widget.accessory) {
        null => null,
        final task => ChromeAccessory(
          title: task.title,
          subtitle: task.subtitle,
          symbol: task.icon?.sfSymbol,
          action: task.action?.toChrome(),
        ),
      },
    ),
    active: active,
  );

  FcLayout _layout(BuildContext context, {required bool sidebar}) =>
      FcLayout.resolve(
        media: MediaQuery.of(context),
        apple: context.fc.isApple,
        sidebar: sidebar,
      );

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final media = MediaQuery.of(context);
    final layout = _layout(context, sidebar: _sidebar);
    final active = FcActiveScope.of(context);
    _updateClaim(layout, active: active);

    final body = ShellScope(
      controller: _controller,
      outer: media,
      takesAction:
          !fc.isApple &&
          layout.navigation.isAtSide &&
          widget.sidebarHeader != null,
      child: FcActiveScope(
        active: active,
        child: KeyedSubtree(key: _body, child: widget.body),
      ),
    );
    final frame = ShellFrame(
      destinations: widget.destinations,
      selected: widget.selected,
      onSelect: _select,
      layout: layout,
      cover: _controller.cover,
      action: _controller.action,
      accessory: widget.accessory,
      header: widget.sidebarHeader,
      footer: widget.sidebarFooter,
      onToggleSidebar: () => _onSidebar(!_sidebar),
      body: body,
    );
    return FcLayoutScope(
      layout: layout,
      child: switch (fc.language) {
        // The system adds the space of its bars to the insets of the window.
        _ when _claim != null => body,
        DesignLanguage.material => MaterialShell(frame),
        _ => AppleShell(frame),
      },
    );
  }
}

/// What the shells of both platforms are built from.
@immutable
final class ShellFrame {
  const ShellFrame({
    required this.destinations,
    required this.selected,
    required this.onSelect,
    required this.layout,
    required this.cover,
    required this.action,
    required this.accessory,
    required this.header,
    required this.footer,
    required this.onToggleSidebar,
    required this.body,
  });

  final List<FcDestination> destinations;
  final String selected;
  final ValueChanged<String> onSelect;
  final FcLayout layout;
  final TabCover cover;
  final RailAction action;
  final FcAccessory? accessory;
  final FcBarItem? header;
  final FcBarItem? footer;
  final VoidCallback onToggleSidebar;
  final Widget body;
}
