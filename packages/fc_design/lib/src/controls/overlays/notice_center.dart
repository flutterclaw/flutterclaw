import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../../material/motion.dart';
import 'notice_apple.dart';
import 'notice_material.dart';
import 'overlay.dart';

/// What a notice says.
@immutable
final class Notice {
  const Notice({
    required this.text,
    required this.icon,
    required this.action,
    required this.onAction,
    this.onGone,
  });

  final String text;
  final FcIcon? icon;
  final String? action;
  final VoidCallback? onAction;
  final VoidCallback? onGone;

  /// Long enough to read it, and to reach the button.
  Duration get time => Duration(
    milliseconds: (2500 + text.length * 50).clamp(
      onAction == null ? 4000 : 8000,
      10000,
    ),
  );
}

/// The notices of one overlay, of which one is shown at a time.
class NoticeCenter {
  NoticeCenter._(this._overlay);

  final OverlayState _overlay;

  /// What stands at the bottom of the pages, by the context of each.
  final insets = <BuildContext>{};

  GlobalKey<_NoticeState>? _shown;

  // Goes away together with the overlay.
  static final _centers = Expando<NoticeCenter>();

  /// [context] can also be that of the overlay, for news that no page tells.
  static NoticeCenter of(BuildContext context) => on(switch (context) {
    StatefulElement(:final OverlayState state) => state,
    _ => Overlay.of(context, rootOverlay: true),
  });

  static NoticeCenter on(OverlayState overlay) =>
      _centers[overlay] ??= NoticeCenter._(overlay);

  /// How many menus are open. A notice lies over everything, and a menu that
  /// opens at the bottom would be below it: it waits until the menu has closed.
  final menus = ValueNotifier<int>(0);

  /// How a notice looks that the page of [context] shows.
  Surroundings surroundingsOf(BuildContext context) =>
      Surroundings.of(context, _overlay);

  /// [caller] may be gone already.
  void show(BuildContext caller, Surroundings surroundings, Notice notice) {
    if (!_overlay.mounted) return;
    _shown?.currentState?.leave();
    final key = _shown = GlobalKey<_NoticeState>();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _NoticeView(
        surroundings: surroundings,
        key: key,
        center: this,
        caller: caller,
        notice: notice,
        onGone: () {
          entry
            ..remove()
            ..dispose();
          if (_shown == key) _shown = null;
        },
      ),
    );
    _overlay.insert(entry);
  }

  /// How much of the bottom of the window is taken by what stands there.
  double _taken(double height) {
    final overlay = _overlay.context.findRenderObject();
    var taken = 0.0;
    for (final context in insets) {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: overlay).dy;
      taken = math.max(taken, height - top);
    }
    // Something that fills the window is not in the way but below.
    return taken > height * 0.6 ? 0 : math.max(0, taken);
  }
}

class _NoticeView extends StatefulWidget {
  const _NoticeView({
    required this.surroundings,
    required this.center,
    required this.caller,
    required this.notice,
    required this.onGone,
    super.key,
  });

  final Surroundings surroundings;
  final NoticeCenter center;

  /// Its padding tells which bars lie over the page. It may be gone.
  final BuildContext caller;

  final Notice notice;
  final VoidCallback onGone;

  @override
  State<_NoticeView> createState() => _NoticeState();
}

class _NoticeState extends State<_NoticeView> with TickerProviderStateMixin {
  /// 0 is out of sight, 1 is there.
  late final _shown = AnimationController(vsync: this);

  /// How far a finger has pulled it down.
  late final _pulled = SpringValue(vsync: this, initial: 0, visibleDelta: 0.3);

  Timer? _timer;
  var _leaving = false;
  var _held = false;

  /// What it stands on, and which part of it are the bars of the caller's page.
  double? _bottom;
  double _bars = 0;

  @override
  void initState() {
    super.initState();
    widget.center.menus.addListener(_onMenu);
    _measure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bottom == null) {
      _bottom = _ground();
      _go(1);
      _wait();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.center.menus.removeListener(_onMenu);
    _shown.dispose();
    _pulled.dispose();
    // The tree is being taken apart, and whoever listens may change it.
    if (widget.notice.onGone case final onGone?) scheduleMicrotask(onGone);
    super.dispose();
  }

  double _ground() {
    final media = MediaQuery.of(context);
    if (widget.caller.mounted) {
      final page = widget.caller.getInheritedWidgetOfExactType<MediaQuery>();
      _bars = page?.data.padding.bottom ?? 0;
    }
    return [
      media.viewInsets.bottom,
      media.viewPadding.bottom,
      _bars,
      widget.center._taken(media.size.height),
    ].reduce(math.max);
  }

  /// Looks after each frame that is drawn anyway; it asks for none.
  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ground = _ground();
      if ((ground - _bottom!).abs() > 0.5) setState(() => _bottom = ground);
      _measure();
    });
  }

  Future<void> _go(double to, {double velocity = 0}) {
    final motion = context.fc.motion;
    if (motion.reduced || to == 0 && velocity == 0) {
      return _shown.animateTo(to, duration: motion.duration(FcMove.fade));
    }
    return _shown.animateWith(
      SpringSimulation(
        motion.spring(FcMove.regular),
        _shown.value,
        to,
        velocity,
        snapToEnd: true,
        tolerance: const Tolerance(distance: 0.004, velocity: 0.04),
      ),
    );
  }

  bool get _isBehindMenu => widget.center.menus.value > 0;

  void _onMenu() {
    if (!mounted) return;
    setState(() {});
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    if (_held || _leaving || _isBehindMenu) return;
    // Who uses a screen reader needs more time to find the button.
    final patient = MediaQuery.accessibleNavigationOf(context);
    if (patient && widget.notice.onAction != null) return;
    _timer = Timer(widget.notice.time * (patient ? 2 : 1), leave);
  }

  void _hold(bool value) {
    if (_held == value) return;
    _held = value;
    _wait();
  }

  Future<void> leave() async {
    if (_leaving || !mounted) return;
    _leaving = true;
    _timer?.cancel();
    await _go(0);
    if (mounted) widget.onGone();
  }

  void _act() {
    if (_leaving) return;
    widget.notice.onAction!();
    leave();
  }

  void _onPull(DragUpdateDetails details) {
    final next = _pulled.value + details.primaryDelta!;
    // It gives way a little upward, but there is nothing there.
    _pulled.jumpTo(next > 0 ? next : next * 0.3);
  }

  void _onPulled(DragEndDetails details) {
    _hold(false);
    final velocity = details.primaryVelocity ?? 0;
    if (_pulled.value > 24 && velocity > -100 || velocity > 400) {
      leave();
    } else {
      final motion = context.fc.motion;
      _pulled.animateTo(
        0,
        motion.spring(FcMove.regular),
        velocity: velocity,
        jump: motion.reduced,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final notice = widget.notice;
    final action = notice.onAction == null ? null : _act;
    final margin = FcWidth.of(context).margin;
    return SpringBuilder(
      value: _bottom!,
      move: FcMove.regular,
      visibleDelta: 0.3,
      builder: (context, bottom, child) => Positioned(
        left: margin,
        right: margin,
        bottom: bottom + (fc.isApple ? FcSpace.x2 : FcSpace.x3),
        child: child!,
      ),
      child: AnimatedBuilder(
        animation: Listenable.merge([_shown, _pulled]),
        builder: (context, child) {
          final t = _shown.value;
          final far = fc.motion.reduced ? 0.0 : (1 - t) * 40;
          return Opacity(
            opacity: t.clamp(0, 1),
            child: Transform.translate(
              offset: Offset(0, far + _pulled.value),
              child: child,
            ),
          );
        },
        child: _AwayWhile(
          _isBehindMenu,
          child: Semantics(
            container: true,
            liveRegion: true,
            onDismiss: leave,
            child: MouseRegion(
              onEnter: (_) => _hold(true),
              onExit: (_) => _hold(false),
              child: GestureDetector(
                excludeFromSemantics: true,
                onVerticalDragStart: (_) => _hold(true),
                onVerticalDragUpdate: _onPull,
                onVerticalDragEnd: _onPulled,
                onVerticalDragCancel: () => _hold(false),
                child: widget.surroundings.wrap(
                  fc.isApple
                      ? AppleNotice(notice, onAction: action)
                      : MaterialNotice(notice, onAction: action),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes [child] out of sight and out of reach, but keeps it.
class _AwayWhile extends StatelessWidget {
  const _AwayWhile(this.isAway, {required this.child});

  final bool isAway;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: isAway,
    child: ExcludeSemantics(
      excluding: isAway,
      child: AnimatedOpacity(
        opacity: isAway ? 0 : 1,
        duration: context.fc.motion.duration(FcMove.fade),
        child: Align(heightFactor: 1, child: child),
      ),
    ),
  );
}
