import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../camera/temp_files.dart';
import '../error_kind.dart';
import 'engine_calls.dart';
import 'phone_web_view.dart';
import 'profile_keeper.dart';
import 'shown_page.dart';
import 'web_engine.dart';

final Logger _log = Logger('app.device.web');

/// Web pages without a window, in the browser of the system.
final class PhoneWebViews implements WebViews {
  PhoneWebViews({
    required this._engine,
    required this._keeper,
    required this._show,
    required this._files,
    required this._isOnScreen,
    required this.memoryWarnings,
    this._patience = const Duration(seconds: 30),
    this._clock = const SystemClock(),
  });

  /// So long a page of another profile may take to come back to.
  static const Duration _quiet = Duration(minutes: 2);

  final WebEngine _engine;
  final ProfileKeeper _keeper;
  final ShowPage _show;
  final TemporaryFiles _files;
  final bool Function() _isOnScreen;
  final Clock _clock;

  /// Everything else of the browser waits for each step.
  final Duration _patience;

  /// Opening, closing and forgetting change the store and the proxy of all
  /// pages, so they happen one after the other.
  final Mutex _mutex = Mutex();
  final Map<PhoneWebView, String> _open = {};
  bool _isShowing = false;

  @override
  final Stream<void> memoryWarnings;

  @override
  Future<WebView> open({
    required String profile,
    required Future<bool> Function(Uri address) allows,
    required Uri proxy,
    Set<String> homeHosts = const {},
  }) => _mutex.run(() async {
    await _makeRoomFor(profile);
    await _translated(() async {
      if (await _keeper.owner() != profile) {
        // Emptied first and noted second: if the app ends in between, it is
        // emptied once more.
        await _engine.clear();
        await _keeper.hand(profile);
      }
      await _engine.route(proxy);
    });
    final view = PhoneWebView(
      allows: allows,
      show: _showOne,
      files: _files,
      isOnScreen: _isOnScreen,
      onClosed: _forgetView,
      begin: (listener, dress) =>
          _translated(() => _openPage(listener, homeHosts, dress)),
      clock: _clock,
    );
    _open[view] = profile;
    try {
      await view.start();
    } on Object {
      await view.close();
      rethrow;
    }
    return view;
  });

  Future<EnginePage> _openPage(
    PageListener listener,
    Set<String> homeHosts,
    PageDress dress,
  ) {
    final opening = _engine.open(listener, homeHosts, dress);
    return opening.timeout(
      _patience,
      onTimeout: () {
        // It may come after all.
        opening
            .then((page) => tellEngine(page.close), onError: (Object _) {})
            .ignore();
        throw TimeoutException('opening a page');
      },
    );
  }

  /// Only pages of one profile can be open, because they share the store.
  Future<void> _makeRoomFor(String profile) async {
    final others = [
      for (final MapEntry(:key, :value) in _open.entries)
        if (value != profile) key,
    ];
    for (final view in others) {
      final idle = view.idleFor;
      if (idle == null || idle < _quiet) {
        throw const PhoneUnavailable(
          Obstacle.busy,
          'Another agent is using the browser. Try again in a few minutes.',
        );
      }
    }
    for (final view in others) {
      view.onCrashed();
      await view.close();
    }
  }

  /// Closes all pages. The store stays as it is, for the next start.
  Future<void> close() => _mutex.run(() async {
    for (final view in _open.keys.toList()) {
      await view.close();
    }
  });

  void _forgetView(PhoneWebView view) {
    if (_open.remove(view) == null || _open.isNotEmpty) return;
    unawaited(
      _mutex.run(() async {
        if (_open.isNotEmpty) return;
        // A worker of a page can go on for a while without it.
        try {
          await _engine.route(null).timeout(_patience);
        } on Exception catch (error) {
          _log.info('The way out could not be closed: ${kindOf(error)}');
        }
      }),
    );
  }

  /// Two pages cannot ask for the user at the same time.
  Future<bool> _showOne(ShownPage page, CancelToken end) async {
    if (_isShowing) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'The user is looking at another page right now.',
      );
    }
    _isShowing = true;
    try {
      return await _show(page, end);
    } finally {
      _isShowing = false;
    }
  }

  @override
  Future<void> forget(String profile) => _mutex.run(() async {
    if (await _translated(_keeper.owner) case final owner
        when owner != profile && owner != '') {
      return;
    }
    for (final MapEntry(:key, :value) in _open.entries.toList()) {
      if (value != profile) continue;
      key.onCrashed();
      await key.close();
    }
    await _translated(() async {
      await _engine.clear();
      await _keeper.hand(null);
    });
  });

  Future<T> _translated<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(_patience * 2);
    } on PhoneUnavailable {
      rethrow;
    } on PhoneFailed {
      rethrow;
    } on Exception catch (error) {
      _log.warning('The browser of the system failed: ${kindOf(error)}');
      throw const PhoneFailed('The browser of the phone could not be opened.');
    }
  }
}
