import 'dart:async';
import 'dart:io' show File;

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_native/fc_native.dart'
    show NativeException, NativeSettingsPage, SystemEvent, UiAttached;
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import '../app/app.dart' show createNavigator;
import '../app/navigation/app_navigator.dart';
import '../app/services/app_lock.dart';
import '../app/services/log_book.dart';
import '../app/state/preferences.dart';
import '../device/error_kind.dart';
import 'core/app_core.dart';
import 'core/surroundings.dart';
import 'errors/start_guard.dart';
import 'window/app_window.dart';
import 'window/first_words.dart';
import 'window/last_place.dart';
import 'window/stay_on.dart';

final Logger _log = Logger('app.start');

/// The app of this process: its parts, and a window as soon as somebody wants
/// to look at it. Android also starts the process for its service, for an alarm
/// or for a button in a notification, and iOS for work in the background.
final class RunningApp {
  RunningApp(this._around, {required this.log, required this._show});

  final Surroundings _around;
  final LogBook log;

  /// Puts a widget into the window.
  final void Function(Widget app) _show;

  final LiveValue<Opening> opening = LiveValue(const OpeningGoesOn());
  late final StartGuard _guard = StartGuard(
    _around.paths.starts,
    now: _around.now,
  );
  late final Preferences preferences = Preferences.read(
    _around.paths.preferences,
  );
  late final AppNavigator navigator = createNavigator(_firstPlace());
  late final AppLock lock = AppLock(
    _around.native.lock,
    preferences,
    setUpScreenLock: _around.isAndroid ? _setUpScreenLock : null,
  );

  /// While it is open.
  AppCore? core;
  PlaceKeeper? _places;
  FirstWords? _words;
  StayOn? _stayOn;
  StreamSubscription<SystemEvent>? _windows;
  bool _hasWindow = false;
  bool _isClosed = false;

  /// Completes when everything is open, but for the agents of this phone, which
  /// start behind it.
  Future<void> start() async {
    _guard.begin();
    final hasUi = _hasUi();
    unawaited(hasUi.then((hasUi) => hasUi ? _openWindow() : null));
    await _open();
    // A window that was there before anything else is told by nobody.
    await hasUi;
  }

  Future<bool> _hasUi() async {
    try {
      return await _around.native.system.hasUi();
    } on NativeException catch (error) {
      _log.warning('A window or not? ${error.code.name}');
      return true;
    }
  }

  Future<void> _setUpScreenLock() async {
    try {
      await _around.native.system.openSettings(NativeSettingsPage.screenLock);
    } on NativeException catch (error) {
      _log.warning('No page for the screen lock: ${error.code.name}');
    }
  }

  Place _firstPlace() => firstPlace(
    preferences,
    now: _around.now(),
    isErasing: File(_around.paths.phone.erasing).existsSync(),
  );

  void _openWindow() {
    if (_hasWindow || _isClosed) return;
    _hasWindow = true;
    // The process may have started before the phone was unlocked.
    if (preferences.readAgain()) navigator.place = _firstPlace();
    _show(
      AppWindow(
        opening: opening,
        preferences: preferences,
        onRetry: () => unawaited(_open()),
      ),
    );
    // What was in the way may be gone, now that somebody holds the phone.
    if (opening.value is OpeningFailed) unawaited(_open());
    _greet();
  }

  Future<void> _open() async {
    opening.value = const OpeningGoesOn();
    await _windows?.cancel();
    _windows = null;
    try {
      final core = this.core = await AppCore.open(
        _around,
        preferences: preferences,
        navigator: navigator,
        lock: lock,
        log: log,
        guard: _guard,
      );
      if (_isClosed) return await core.close();
      _windows = core.works.others.listen(_hear);
      _places = PlaceKeeper(
        navigator: navigator,
        preferences: preferences,
        isVisible: core.works.isVisible,
        now: _around.now,
      )..start();
      _words = FirstWords(core, _guard, home: _around.paths.phone.home);
      if (_around.isAndroid) _stayOn = StayOn(core, now: _around.now)..start();
      opening.value = Opened(core);
      _greet();
      await _takeLaunch(core);
    } on Object catch (error, stack) {
      _log.severe('The app cannot open: ${kindOf(error)}', null, stack);
      if (_isClosed) return;
      // Nobody else listens now, and a window has to say what is wrong.
      _windows = _around.native.system.events.listen(_hear);
      opening.value = const OpeningFailed();
      // One that came in the meantime was told to parts that are closed now.
      if (!_hasWindow && await _hasUi()) _openWindow();
    }
  }

  void _hear(SystemEvent event) {
    if (event case UiAttached(isAttached: true)) _openWindow();
  }

  /// When the pages are on the screen, which can be some frames from now.
  void _greet() {
    if (_isClosed || !_hasWindow || _words == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isClosed) return;
      if (navigator.state == null) return _greet();
      _words?.say();
      _stayOn?.look();
    });
  }

  /// What the app was opened for. Everything after it arrives as an event.
  Future<void> _takeLaunch(AppCore core) async {
    try {
      final launch = await _around.native.system.takeLaunch();
      if (launch != null) core.works.launches.take(launch);
    } on NativeException catch (error) {
      _log.warning('Opened for what? ${error.code.name}');
    }
  }

  /// Ends everything in good order. On a phone the system ends the process
  /// instead, and nothing may depend on this.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _guard.close();
    await _windows?.cancel();
    await _words?.close();
    await _stayOn?.close();
    await _places?.close();
    await core?.close();
    opening.close();
  }
}
