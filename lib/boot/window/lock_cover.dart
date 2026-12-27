import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_native/fc_native.dart' show NativeCover;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter/widgets.dart';

import '../../app/services/app_lock.dart';
import '../../words/words.dart';
import 'lock_page.dart';

/// Stands between the window and all pages, and tells the door of the app who
/// comes and goes.
///
/// Before the door has opened for the first time, [child] is not built. Later it
/// stays as it was, with its sheets and what was typed, but it is not drawn, not
/// read aloud, gets no touch and no key, and does not move.
class LockCover extends StatefulWidget {
  const LockCover({required this.lock, required this.child, super.key});

  final AppLock lock;
  final Widget child;

  @override
  State<LockCover> createState() => _LockCoverState();
}

class _LockCoverState extends State<LockCover> with WidgetsBindingObserver {
  late final StreamSubscription<DoorState> _changes;
  bool _wasOpen = false;
  bool _isOnScreen = true;
  bool _isActive = true;
  NativeCover? _cover;

  /// Whether there is a page to go back to behind the door, and what the system
  /// knows.
  bool _canGoBack = false;
  bool _wasTold = true;

  AppLock get _lock => widget.lock;
  bool get _isOpen => _lock.isOpen;

  @override
  void initState() {
    super.initState();
    _lock.begin();
    _wasOpen = _isOpen;
    final life = WidgetsBinding.instance.lifecycleState;
    _isOnScreen = _shows(life);
    _isActive = life == null || life == AppLifecycleState.resumed;
    // Before the pages, so that this is the first to hear of the back button.
    WidgetsBinding.instance.addObserver(this);
    _changes = _lock.state.changes.listen((_) => _onChange());
    WidgetsBinding.instance.addPostFrameCallback((_) => _askIfWanted());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setCover();
  }

  static bool _shows(AppLifecycleState? life) => switch (life) {
    // Something of the system lies above the app.
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isActive = state == AppLifecycleState.resumed;
    final isOnScreen = _shows(state);
    if (isOnScreen != _isOnScreen) {
      _isOnScreen = isOnScreen;
      isOnScreen ? unawaited(_return()) : _lock.left();
    }
    _askIfWanted();
  }

  Future<void> _return() async {
    await _lock.returned();
    if (!mounted || _cover == null) return;
    // Alerts of the system lie above everything that is drawn here.
    if (!_isOpen) await FcNativeDialogs.close();
    // The first frame may still be on its way to the screen when it has ended.
    for (var i = 0; i < 2; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    await _lock.reveal();
  }

  void _onChange() {
    _setCover();
    if (_lock.state.value.door != Door.ajar) _tellBack();
    setState(() => _wasOpen |= _isOpen);
    _askIfWanted();
  }

  /// Only when nothing of the system is above the app, or it would be refused.
  void _askIfWanted() {
    if (!mounted || !_isActive || !_lock.state.value.wantsToAsk) return;
    unawaited(_lock.unlock(context.words.bootLockReason));
  }

  void _setCover() {
    final colors = context.colors;
    final next = _lock.isOn
        ? NativeCover(
            color: colors.page.toARGB32(),
            symbolColor: colors.textTertiary.toARGB32(),
          )
        : null;
    if (next == _cover) return;
    _cover = next;
    unawaited(_lock.cover(next));
  }

  // Back leaves the app, instead of a page behind the door. Android 13 and later
  // do that by themselves when the app does not want to handle it.

  @override
  Future<bool> didPopRoute() async {
    if (_isOpen) return false;
    await SystemNavigator.pop();
    return true;
  }

  bool _onNavigation(NavigationNotification notification) {
    _canGoBack = notification.canHandlePop;
    // Otherwise the app passes it on to the system.
    return !_isOpen;
  }

  void _tellBack() {
    if (_isOpen == _wasTold) return;
    _wasTold = _isOpen;
    unawaited(SystemNavigator.setFrameworkHandlesBack(_isOpen && _canGoBack));
  }

  @override
  Widget build(BuildContext context) {
    final isOpen = _isOpen;
    final media = MediaQuery.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_wasOpen)
          // Bars of the system belong to pages that are visible in this sense.
          Visibility(
            visible: isOpen,
            maintainState: true,
            child: MediaQuery(
              data: isOpen ? media : media.copyWith(supportsAnnounce: false),
              child: ExcludeFocus(
                excluding: _lock.state.value.door == Door.closed,
                child: NotificationListener<NavigationNotification>(
                  onNotification: _onNavigation,
                  child: widget.child,
                ),
              ),
            ),
          ),
        if (!isOpen) LockPage(lock: _lock),
      ],
    );
  }
}
