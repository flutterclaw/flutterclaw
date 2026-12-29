import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../camera/temp_files.dart';
import '../error_kind.dart';
import 'engine_calls.dart';
import 'kept_sign_ins.dart';
import 'phone_web_view.dart';
import 'shown_page.dart';
import 'web_engine.dart';

final Logger _log = Logger('app.device.web');

/// Web pages without a window, in the browser of the system.
///
/// It has one store for the whole app, and version 1 used the same one, so what
/// its agents were signed in to is there.
final class PhoneWebViews implements WebViews {
  PhoneWebViews({
    required this._engine,
    required this._show,
    required this._files,
    required this._isOnScreen,
    required this.memoryWarnings,
    required this.signIns,
    this._patience = const Duration(seconds: 30),
  });

  final WebEngine _engine;
  final ShowPage _show;
  final TemporaryFiles _files;
  final bool Function() _isOnScreen;

  /// Everything else of the browser waits for each step.
  final Duration _patience;

  /// Opening, closing and forgetting change the store and the proxy of all
  /// pages, so they happen one after the other.
  final Mutex _mutex = Mutex();
  final Set<PhoneWebView> _open = {};
  bool _isShowing = false;

  @override
  final Stream<void> memoryWarnings;

  @override
  final KeptSignIns signIns;

  @override
  late final WebCookies cookies = _SharedCookies(_engine.cookies, _mutex);

  @override
  Stream<void> get endings => _endings.stream;
  final StreamController<void> _endings = StreamController.broadcast(
    sync: true,
  );

  @override
  Future<WebView> open({
    required Future<bool> Function(Uri address) allows,
    required Uri proxy,
    Set<String> homeHosts = const {},
    String? Function(String question)? answers,
  }) => _mutex.run(() async {
    await _translated(() => _engine.route(proxy));
    final view = PhoneWebView(
      allows: allows,
      show: _showOne,
      files: _files,
      isOnScreen: _isOnScreen,
      onClosed: _forgetView,
      answers: answers,
      begin: (listener, dress) =>
          _translated(() => _openPage(listener, homeHosts, dress)),
    );
    _open.add(view);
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

  /// Closes all pages. The store stays as it is, for the next start.
  Future<void> close() => _mutex.run(() async {
    for (final view in _open.toList()) {
      await view.close();
    }
  });

  void _forgetView(PhoneWebView view) {
    if (!_open.remove(view) || _open.isNotEmpty) return;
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
  Future<void> forget() {
    _endings.add(null);
    return _mutex.run(() async {
      // A page that is still there would store something once more.
      for (final view in _open.toList()) {
        view.onCrashed();
        await view.close();
      }
      try {
        await signIns.forget();
      } finally {
        try {
          await _translated(_engine.clear);
        } finally {
          // Whoever began meanwhile has not heard of it.
          _endings.add(null);
        }
      }
    });
  }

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

/// Nobody puts a cookie into a store that is being emptied.
final class _SharedCookies implements WebCookies {
  const _SharedCookies(this._cookies, this._mutex);

  final WebCookies _cookies;
  final Mutex _mutex;

  @override
  Future<List<WebCookie>> of(Uri page) => _do(() => _cookies.of(page));

  @override
  Future<bool> set(Uri page, WebCookie cookie) =>
      _do(() => _cookies.set(page, cookie));

  @override
  Future<void> delete(Uri page, WebCookie cookie) =>
      _do(() => _cookies.delete(page, cookie));

  Future<T> _do<T>(Future<T> Function() call) =>
      _mutex.run(() => askEngine(call));
}
