import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../controls/action.dart';
import '../controls/ground.dart';
import '../controls/overlays/notice.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/motion.dart';
import '../foundation/theme.dart';
import 'bar_apple.dart';
import 'bar_item.dart';
import 'bar_material.dart';
import 'edge_frame.dart';
import 'fab.dart';
import 'held_insets.dart';
import 'layout.dart';
import 'native/bar_payload.dart';
import 'native/chrome_spec.dart';
import 'native/native_chrome.dart';
import 'native/title_art.dart';
import 'page_scroll.dart';
import 'shell_scope.dart';
import 'strings.dart';
import 'top_strip.dart';

/// The search field of a page.
@immutable
final class FcPageSearch {
  const FcPageSearch({
    required this.controller,
    required this.hint,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
}

/// One screen: bars, title, scrolling content, and something docked at the
/// bottom.
class FcPage extends StatefulWidget {
  const FcPage({
    required this.title,
    this.subtitle,
    this.titleLeading,
    this.onTitleTap,
    this.titleMenu = const [],
    this.largeTitle = false,
    this.grouped = false,
    this.items = const [],
    this.leading,
    this.slivers,
    this.child,
    this.bottom,
    this.onRefresh,
    this.controller,
    this.primaryAction,
    this.search,
    this.maxWidth,
    this.coversTabs,
    super.key,
  }) : assert(
         (slivers == null) != (child == null),
         'A page has either slivers or a child',
       ),
       assert(
         child == null || !largeTitle && search == null,
         'A large title and a search field scroll with slivers',
       );

  final String title;
  final String? subtitle;

  /// A small widget before the title, such as an orb. The system's bars show a
  /// picture of it.
  final Widget? titleLeading;

  /// Opens the page about what the title names. iOS shows a chevron that points
  /// to it; Android shows none, and such a page is in a menu as well.
  final VoidCallback? onTitleTap;

  /// Opened by a tap on the title, which then shows an arrow downward.
  final List<FcAction> titleMenu;

  /// Shows the title large at the top of the content; it moves into the bar when
  /// the content scrolls. For the first page of a destination.
  final bool largeTitle;

  /// For pages made of groups of rows.
  final bool grouped;

  /// At the end of the bar, the most important last.
  final List<FcBarItem> items;

  /// Replaces the back button: Cancel, or the profile on a first page.
  final FcBarItem? leading;

  /// Content that scrolls below the bars.
  final List<Widget>? slivers;

  /// Content that takes care of scrolling and insets itself. The space covered
  /// by bars is in `MediaQuery.paddingOf`.
  final Widget? child;

  /// A composer or a bar with actions. Rides above the keyboard; the page adds
  /// the space below it, for the home indicator, the tab bar or the keyboard.
  final Widget? bottom;
  final Future<void> Function()? onRefresh;

  /// Of the scroll view made from [slivers].
  final ScrollController? controller;

  /// The one main action: a floating button on Android, a filled button in the
  /// bar on iOS.
  final FcBarItem? primaryAction;
  final FcPageSearch? search;

  /// Of the content made from [slivers]. Defaults to a comfortable width for
  /// [grouped] pages and to all there is for others.
  final double? maxWidth;

  /// Hides the tab bar while the page is open, like a chat does. Pages in the
  /// detail of `FcPanes` do it by themselves.
  final bool? coversTabs;

  @override
  State<FcPage> createState() => _FcPageState();
}

class _FcPageState extends State<FcPage> with WidgetsBindingObserver {
  final _titleKey = GlobalKey();
  ScrollController? _ownScroll;

  /// How much content is above the visible part.
  double _above = 0;

  /// Content is below the top bar.
  bool _under = false;

  /// The large title has left the content.
  bool _titleGone = false;

  /// Whether it is known what is below the bar. A page that opens at its end,
  /// like a chat, is not faded only while it moves in.
  bool _measured = false;
  bool _fades = false;

  /// The page is on the screen and nothing lies over it.
  bool _active = false;
  ShellController? _shell;
  NativeChrome? _chrome;
  ChromePageClaim? _claim;
  String? _art;

  final _insets = HeldInsets();

  /// The list and the bar, and what they were made from.
  PageParts? _parts;
  DesignLanguage? _language;
  late Widget _content;
  Widget? _bar;

  ScrollController get _scroll =>
      widget.controller ?? (_ownScroll ??= ScrollController());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = ShellScope.maybeOf(context)?.controller;
    if (shell != _shell) {
      _shell?.reselected.removeListener(_onReselected);
      _shell?.cover.remove(this);
      _shell?.action.offer(this, null);
      _shell = shell?..reselected.addListener(_onReselected);
    }
    final chrome = context.fc.language == DesignLanguage.glass
        ? NativeChromeScope.maybeOf(context)
        : null;
    if (chrome != _chrome) {
      _claim?.release();
      _chrome?.settled.removeListener(_onSettled);
      _chrome = chrome?..settled.addListener(_onSettled);
      _insets.forget();
      _art = null;
      _claim = chrome?.claimPage()
        ?..onItem = _onNativeItem
        ..onBack = _onBack
        ..onTitle = _onNativeTitle;
    }
  }

  @override
  void dispose() {
    _shade.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _shell?.reselected.removeListener(_onReselected);
    _shell?.cover.remove(this);
    _shell?.action.offer(this, null);
    _claim?.release();
    _chrome?.settled.removeListener(_onSettled);
    _ownScroll?.dispose();
    super.dispose();
  }

  @override
  void handleStatusBarTap() {
    super.handleStatusBarTap();
    if (_active) _scrollToTop();
  }

  void _onSettled() {
    if (_insets.settled()) setState(() {});
  }

  void _onReselected() {
    // Next to a list, its detail stays where it is.
    final pane = context.getInheritedWidgetOfExactType<FcPaneScope>();
    if (_active && (pane == null || pane.index == 0)) _scrollToTop();
  }

  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    for (final position in _scroll.positions.toList()) {
      if (position.pixels <= position.minScrollExtent) continue;
      final duration = context.fc.motion.duration(FcMove.large);
      if (duration == Duration.zero) {
        position.jumpTo(position.minScrollExtent);
      } else {
        position.animateTo(
          position.minScrollExtent,
          duration: duration,
          curve: Curves.fastLinearToSlowEaseIn,
        );
      }
    }
  }

  /// How much of the content goes on below the visible part.
  double _below = 0;

  /// How strong the content fades above what is docked. What ends there is not
  /// covered, nor the mark around it when it has the focus.
  final _shade = ValueNotifier<double>(1);

  bool _onMetrics(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical) return false;
    // In a list that grows upward, what is after the visible part is on top.
    _above = metrics.axisDirection == AxisDirection.up
        ? metrics.extentAfter
        : metrics.extentBefore;
    _below = metrics.axisDirection == AxisDirection.up
        ? metrics.extentBefore
        : metrics.extentAfter;
    // A list also reports while it is laid out, when nothing can be measured.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _updateBar());
    } else {
      _updateBar();
    }
    return false;
  }

  void _updateBar() {
    if (!mounted) return;
    _shade.value = (_below / _Shade.height).clamp(0, 1);
    final title = _titleKey.currentContext?.findRenderObject();
    final titleHeight = title is RenderBox && title.hasSize
        ? title.size.height
        : 0.0;
    final under = _above > 0.5;
    final gone = _above > titleHeight - FcSpace.x2;
    final fades = _measured;
    _measured = true;
    if (under == _under && gone == _titleGone) return;
    setState(() {
      _under = under;
      _titleGone = gone;
      _fades = fades;
    });
  }

  void _onNativeItem(String id, List<int> path) {
    final items = [_leading, widget.primaryAction, ...widget.items];
    for (final item in items) {
      if (item != null && item.id == id) return runBarItem(item, path);
    }
  }

  void _onNativeTitle(List<int> path) =>
      path.isEmpty ? widget.onTitleTap?.call() : widget.titleMenu.runAt(path);

  /// Leaves the page: the route it is in, or the page around its pane.
  void _onBack() => _back?.call();

  VoidCallback? get _back {
    final pane = context.getInheritedWidgetOfExactType<FcPaneScope>();
    // The inspector stands beside a page and is none itself.
    if (pane?.index == 2) return null;
    if (ModalRoute.of(context)?.canPop ?? false) {
      return () => Navigator.maybePop(context);
    }
    return pane?.onBack;
  }

  /// The button at the start of the bar that is not the back arrow.
  FcBarItem? get _leading {
    if (widget.leading case final leading?) return leading;
    final route = ModalRoute.of(context);
    if (route is! PageRoute<Object?> || !route.fullscreenDialog) return null;
    return FcBarItem(
      id: 'close',
      label: context.strings.close,
      icon: FcIcon.close,
      onPressed: () => Navigator.maybePop(context),
    );
  }

  void _updateClaim(FcPaneScope? pane) {
    final claim = _claim;
    if (claim == null) return;
    if (!_active) return claim.update(null, pane: pane?.index ?? 0);
    final leading = _leading;
    claim.update(
      pane: pane?.index ?? 0,
      ChromeColumn(
        page: claim.id,
        start: pane?.start,
        width: pane?.width,
        title: widget.title,
        subtitle: widget.subtitle,
        titleVisible: !widget.largeTitle || _titleGone,
        art: widget.titleLeading == null ? null : _art,
        artMoves:
            !context.fc.motion.reduced && TitleArt.moves(widget.titleLeading),
        titleTappable: widget.onTitleTap != null,
        titleMenu: widget.titleMenu.toChrome(),
        back: leading == null && _back != null ? context.strings.back : null,
        leading: leading?.toChrome(),
        items: [
          for (final item in widget.items) item.toChrome(),
          ?widget.primaryAction?.toChrome(prominent: true),
        ],
        scrolledUnder: _under,
      ),
    );
  }

  /// Announces to the shell whether the tab bar has to go, and returns whether
  /// this page covers it.
  bool _updateCover(FcPaneScope? pane, FcLayout layout) {
    final cover = _shell?.cover;
    if (cover == null || !layout.navigation.atBottom) {
      cover?.remove(this);
      return false;
    }
    final covers = widget.coversTabs ?? pane?.covers ?? false;
    if (covers && Visibility.of(context)) {
      cover.add(
        this,
        ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation,
      );
    } else {
      cover.remove(this);
    }
    return covers;
  }

  /// Gives the main action of a list to the rail, and returns whether it is there.
  bool _updateRail(FcPaneScope? pane) {
    final shell = ShellScope.maybeOf(context);
    final takes = shell != null && shell.takesAction && (pane?.index ?? 0) == 0;
    _shell?.action.offer(
      this,
      takes && Visibility.of(context) ? widget.primaryAction : null,
    );
    return takes && widget.primaryAction != null;
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final layout = FcLayout.of(context);
    final pane = FcPaneScope.maybeOf(context);
    _active = FcActiveScope.of(context);
    // A page can be popped from above it: then it has a way back to show.
    ModalRoute.canPopOf(context);
    _updateClaim(pane);
    final covers = _updateCover(pane, layout);
    final material = fc.language == DesignLanguage.material;
    final fab = _updateRail(pane) || !material ? null : widget.primaryAction;

    final color = widget.grouped ? fc.colors.groupedPage : fc.colors.page;
    final now = PageParts(
      page: widget,
      leading: _leading,
      back: _back == null ? null : _onBack,
      scrolledUnder: _under,
      titleGone: !widget.largeTitle || _titleGone,
      titleKey: _titleKey,
      color: color,
      fab: fab,
    );
    // A page is also built when another one covers it. Its bar and its list are
    // left alone then: the picture has enough to do for the other page.
    if (now != _parts || fc.language != _language) {
      _parts = now;
      _language = fc.language;
      _content = widget.child ?? PageScroll(now, controller: _scroll);
      _bar = switch (fc.language) {
        DesignLanguage.material => widget.largeTitle ? null : MaterialBar(now),
        _ => AppleBar(now),
      };
    }
    final native = _claim != null;

    var content = _content;
    content = NotificationListener<ScrollMetricsNotification>(
      onNotification: (note) => _onMetrics(note.metrics, note.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (note) => _onMetrics(note.metrics, note.depth),
        child: content,
      ),
    );
    if (widget.bottom != null) {
      content = _Shade(color: color, strength: _shade, child: content);
    }
    if (native) {
      content = _BarShade(
        color: color,
        isOn: _under,
        fades: _fades,
        child: content,
      );
    }
    Widget result = PrimaryScrollController(
      controller: _scroll,
      child: EdgeFrame(
        top: native ? null : _bar,
        bottom: switch (widget.bottom) {
          // The page itself does not see its bar in the padding around it.
          final bottom? => FcNoticeInset(
            child: SafeArea(top: false, bottom: false, child: bottom),
          ),
          null => null,
        },
        float: fab == null ? null : PageFab(fab, extended: !_under),
        body: FabScope(
          label: fab?.label,
          child: OnGroups(isOn: widget.grouped, child: content),
        ),
      ),
    );
    if (widget.onRefresh case final refresh?) {
      // Nobody pulls a page with a keyboard.
      result = CallbackShortcuts(
        bindings: {
          for (final keys in const [
            SingleActivator(LogicalKeyboardKey.f5),
            SingleActivator(LogicalKeyboardKey.keyR, control: true),
            SingleActivator(LogicalKeyboardKey.keyR, meta: true),
          ])
            keys: () => unawaited(refresh()),
        },
        child: result,
      );
    }
    // A page over the whole app has nothing above it that text fields and ink
    // could draw on.
    if (material) {
      result = Material(type: MaterialType.transparency, child: result);
    }
    // Also behind the keyboard: one that moves away, or that has round corners,
    // would show the black of an empty window.
    result = ColoredBox(color: color, child: result);
    if (_chrome case final chrome? when widget.titleLeading != null) {
      result = Stack(
        fit: StackFit.expand,
        children: [
          // Painted where the page then covers it, because only what is painted
          // can become a picture.
          Align(
            child: TitleArt(
              chrome: chrome,
              onPicture: (key) {
                if (key != _art) setState(() => _art = key);
              },
              child: widget.titleLeading!,
            ),
          ),
          result,
        ],
      );
    }
    if (native) {
      return MediaQuery(
        data: _insets.of(
          MediaQuery.of(context),
          active: _active,
          direction: Directionality.of(context),
          room: TopRoom.of(context),
        ),
        child: result,
      );
    }
    // Also where it changes nothing: a page that is built around differently after a
    // turn of the phone loses its scroll position and what is being written.
    if (ShellScope.maybeOf(context) case final shell?) {
      return MediaQuery(
        data: covers ? shell.outer : MediaQuery.of(context),
        child: result,
      );
    }
    return result;
  }
}

/// What the bars of both platforms are built from.
@immutable
final class PageParts {
  const PageParts({
    required this.page,
    required this.leading,
    required this.back,
    required this.scrolledUnder,
    required this.titleGone,
    required this.titleKey,
    required this.color,
    required this.fab,
  });

  final FcPage page;
  final FcBarItem? leading;

  /// Null when there is nothing to go back to.
  final VoidCallback? back;
  final bool scrolledUnder;

  /// Whether the bar shows the title.
  final bool titleGone;

  /// Of the large title in the content.
  final GlobalKey titleKey;

  /// Of the page.
  final Color color;

  /// The main action, if it floats over the content.
  final FcBarItem? fab;

  @override
  bool operator ==(Object other) =>
      other is PageParts &&
      identical(other.page, page) &&
      other.leading == leading &&
      other.back == back &&
      other.scrolledUnder == scrolledUnder &&
      other.titleGone == titleGone &&
      other.titleKey == titleKey &&
      other.color == color &&
      other.fab == fab;

  @override
  int get hashCode =>
      Object.hash(page, back, scrolledUnder, titleGone, color, fab);

  /// Space between the edge and the large title, the same as that of the rows
  /// below it.
  double marginOf(BuildContext context) =>
      page.grouped ? FcWidth.of(context).margin : FcSpace.x4;
}

/// Lets content fade out below the bar of the system, whose own effect at the
/// edge only knows the content of UIKit.
class _BarShade extends StatelessWidget {
  const _BarShade({
    required this.color,
    required this.isOn,
    required this.fades,
    required this.child,
  });

  final Color color;
  final bool isOn;
  final bool fades;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      Align(
        alignment: Alignment.topCenter,
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: isOn ? 1 : 0,
            duration: fades
                ? context.fc.motion.duration(FcMove.fade)
                : Duration.zero,
            child: SizedBox(
              height: MediaQuery.paddingOf(context).top,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      color.withValues(alpha: 0.95),
                      color.withValues(alpha: 0.9),
                      color.withValues(alpha: 0),
                    ],
                    // The title of the bar is in the lower half.
                    stops: const [0, 0.85, 1],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Lets content fade out below what is docked at the bottom.
class _Shade extends StatelessWidget {
  const _Shade({
    required this.color,
    required this.strength,
    required this.child,
  });

  final Color color;

  /// From 0 to 1, on Android.
  final ValueListenable<double> strength;
  final Widget child;

  static const double height = shadeAboveDock;

  /// Nothing shows around and below what is docked: rows that go on there look
  /// like a mistake next to an opaque surface.
  Widget _onAndroid(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      Align(
        alignment: Alignment.bottomCenter,
        child: IgnorePointer(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Less where the bar leaves less.
              Flexible(
                child: ValueListenableBuilder(
                  valueListenable: strength,
                  builder: (context, strength, _) => SizedBox(
                    height: height,
                    width: double.infinity,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            color.withValues(alpha: 0),
                            color.withValues(alpha: strength),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: MediaQuery.paddingOf(context).bottom,
                width: double.infinity,
                child: ColoredBox(color: color),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (!context.fc.isApple) return _onAndroid(context);
    // Glass needs something to show, an opaque surface does not.
    final clear = context.fc.language == DesignLanguage.glass;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Align(
          alignment: Alignment.bottomCenter,
          child: IgnorePointer(
            child: SizedBox(
              height: MediaQuery.paddingOf(context).bottom + FcSpace.x3,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      color.withValues(alpha: 0),
                      color.withValues(alpha: clear ? 0.8 : 0.9),
                      color.withValues(alpha: clear ? 0.92 : 1),
                    ],
                    stops: clear ? const [0, 0.45, 1] : const [0, 0.35, 0.6],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
