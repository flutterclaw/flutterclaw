import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../camera/temp_files.dart';
import '../error_kind.dart';
import 'coming_windows.dart';
import 'engine_calls.dart';
import 'page_calls.dart';
import 'page_load.dart';
import 'page_news.dart';
import 'page_picture.dart';
import 'page_settling.dart';
import 'shown_page.dart';
import 'user_turn.dart';
import 'web_engine.dart';

final Logger _log = Logger('app.device.web');

/// One page of the browser of the system, for an agent.
///
/// Whatever comes out of [EnginePage] is written by a stranger.
final class PhoneWebView implements WebView, PageListener {
  PhoneWebView({
    required this._allows,
    required this._show,
    required this._files,
    required this._isOnScreen,
    required this._onClosed,
    required this._begin,
    this._patience = const Duration(seconds: 20),
    this._clock = const SystemClock(),
  }) : _lastUse = _clock.elapsed();

  final Future<bool> Function(Uri address) _allows;
  final ShowPage _show;
  final TemporaryFiles _files;
  final bool Function() _isOnScreen;
  final void Function(PhoneWebView view) _onClosed;

  /// Opens an empty page that is heard by [PageListener].
  final Future<EnginePage> Function(PageListener listener, PageDress dress)
  _begin;
  final Duration _patience;
  final Clock _clock;

  final PageLoad _load = PageLoad();
  late final PageNews _news = PageNews(onTooMuch: onCrashed);
  final ValueNotifier<Uri?> _address = ValueNotifier(null);
  final Completer<void> _ended = Completer();
  final ComingWindows _windows = ComingWindows();
  late final PageCalls _calls = PageCalls(
    page: () => _open,
    ended: _ended.future,
    onHang: () {
      onCrashed();
      return close();
    },
  );
  List<String> _starts = const [];
  EnginePage? _page;
  String _title = '';
  bool _isShown = false;
  bool _isClosed = false;
  int _working = 0;
  Duration _lastUse;

  /// How long nobody has done anything with it. Null while somebody does.
  Duration? get idleFor => _working > 0 ? null : _clock.elapsed() - _lastUse;

  Future<void> start() async => _page = await _begin(this, const PageDress());

  @override
  Uri? get address => _address.value;

  @override
  String get title => _title;

  @override
  Stream<WebNews> get news => _news.stream;

  // What the agent does.

  @override
  Future<void> go(
    Uri address, {
    Duration timeout = const Duration(seconds: 30),
    CancelToken? cancel,
  }) => _work(() async {
    final page = _open;
    cancel?.throwIfCancelled();
    _news.startOver();
    if (!await _isAllowed(address)) {
      _news.tellRefusal(address);
      return;
    }
    cancel?.throwIfCancelled();
    final arrivals = _load.arrivals;
    _load.expect(address);
    final bool isThere;
    try {
      await askEngine(() => page.load(address));
      isThere = await _load.wait(timeout, cancel: cancel);
    } on CancelledException {
      _load.dropped();
      unawaited(tellEngine(page.stop));
      rethrow;
    }
    _throwIfClosed();
    if (_load.failure case final reason?) {
      throw PhoneFailed('The page could not be loaded: $reason');
    }
    if (!isThere) {
      _load.dropped();
      unawaited(tellEngine(page.stop));
      if (_load.arrivals == arrivals) {
        throw PhoneFailed(
          'The page did not answer within ${timeout.inSeconds} seconds.',
        );
      }
    }
  });

  @override
  Future<bool> back() => _leaf((page) => page.back);

  @override
  Future<bool> forward() => _leaf((page) => page.forward);

  Future<bool> _leaf(Future<bool> Function() Function(EnginePage page) turn) =>
      _work(() async {
        final page = _open;
        _load.expect();
        if (!await askEngine(turn(page))) {
          _load.dropped();
          return false;
        }
        if (!await _load.wait(const Duration(seconds: 10))) _load.dropped();
        _throwIfClosed();
        return true;
      });

  @override
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 15),
  }) => _work(() => _calls.runOrClose(body, arguments, timeout));

  @override
  Future<Object?> runInPage(
    String body, {
    Duration timeout = const Duration(seconds: 30),
  }) => _work(() => _calls.runInPage(body, timeout));

  @override
  Future<void> startWith(List<String> scripts) => _work(() async {
    await askEngine(() => _open.startWith(scripts));
    _starts = scripts;
  });

  @override
  String get userAgent => _open.userAgent;

  @override
  Future<void> dress(PageDress dress) => _work(() async {
    final before = _open;
    if (_isShown) throw _isBusy;
    // It does nothing any more, so it says nothing either.
    _page = null;
    await tellEngine(before.close);
    _load.dropped();
    _address.value = null;
    _title = '';
    final EnginePage page;
    try {
      page = await _begin(this, dress);
    } on Object {
      onCrashed();
      rethrow;
    }
    if (_isClosed) {
      await tellEngine(page.close);
      throw PageCalls.gone;
    }
    _page = page;
    if (_starts.isNotEmpty) await askEngine(() => page.startWith(_starts));
  });

  @override
  Future<List<WebCookie>> cookies() =>
      _withCookies((cookies, at) => cookies.of(at), orElse: const []);

  @override
  Future<bool> setCookie(WebCookie cookie) =>
      _withCookies((cookies, at) => cookies.set(at, cookie), orElse: false);

  @override
  Future<void> deleteCookie(WebCookie cookie) =>
      _withCookies((cookies, at) => cookies.delete(at, cookie), orElse: null);

  /// An empty page has none.
  Future<T> _withCookies<T>(
    Future<T> Function(EngineCookies cookies, Uri at) use, {
    required T orElse,
  }) => _work(() async {
    final cookies = _open.cookies;
    final at = address;
    return at == null ? orElse : await askEngine(() => use(cookies, at));
  });

  @override
  Future<void> tap(double x, double y) => _work(() async {
    _news.startOver();
    await _calls.tap(x, y);
  });

  @override
  Future<void> settled({Duration timeout = const Duration(seconds: 5)}) =>
      _work(
        () => settlePage(
          _load,
          _windows,
          _calls,
          timeout: timeout,
          isClosed: () => _isClosed,
        ),
      );

  @override
  Future<PhoneFile> picture({
    bool isWholePage = false,
    int maxSize = 1600,
    PagePart? part,
  }) => _work(
    () => takePicture(
      _open,
      isWholePage: isWholePage && !_isShown,
      maxSize: maxSize,
      part: part,
      files: _files,
      script: _calls.run,
    ),
  );

  @override
  Future<bool> letUserContinue({
    required String askedBy,
    required String reason,
    CancelToken? cancel,
  }) => _work(() async {
    final page = _open;
    cancel?.throwIfCancelled();
    if (!_isOnScreen()) {
      throw const PhoneUnavailable(
        Obstacle.needsScreen,
        'The user does not have FlutterClaw open, so they cannot see the page. '
        'Ask them to open it and try again.',
      );
    }
    if (_isShown) throw _isBusy;
    _news.startOver();
    _isShown = true;
    try {
      final isDone = await showToUser(
        page,
        _show,
        address: _address,
        askedBy: askedBy,
        reason: reason,
        ended: _ended.future,
        cancel: cancel,
      );
      _throwIfClosed();
      return isDone;
    } finally {
      _isShown = false;
    }
  });

  static const PhoneUnavailable _isBusy = PhoneUnavailable(
    Obstacle.busy,
    'The user is looking at this page already.',
  );

  @override
  Future<void> close() => _closing ??= _close();
  Future<void>? _closing;

  /// Whoever closes it twice waits twice: a page that lives writes to the store.
  Future<void> _close() async {
    _isClosed = true;
    _ended.complete();
    _load.close();
    _onClosed(this);
    if (_page case final page?) await tellEngine(page.close);
    _news.close();
  }

  // What the page does.

  @override
  Future<bool> mayOpen(Uri address, {required bool isMainFrame}) async {
    if (_isClosed) return false;
    if (isMainFrame) _load.expect(address);
    final isAllowed = await _isAllowed(address);
    if (_isClosed) return false;
    if (!isAllowed) {
      _news.tellRefusal(address);
      if (isMainFrame) _load.dropped();
    }
    return isAllowed;
  }

  @override
  Future<bool> mayLoad(Uri address, {required bool isMainFrame}) async {
    if (_isClosed) return false;
    if (await _isAllowed(address)) return !_isClosed;
    _news.tellRefusal(address);
    if (isMainFrame) _load.dropped();
    return false;
  }

  /// No answer in time is a no: the page waits for it.
  Future<bool> _isAllowed(Uri address) async {
    try {
      return await _allows(address).timeout(_patience);
    } on Object catch (error) {
      _log.info('An address could not be checked: ${kindOf(error)}');
      return false;
    }
  }

  @override
  void onStarted() => _load.started();

  @override
  void onMoved(Uri address) {
    if (_isClosed) return;
    final isEmpty = address.scheme == 'about' && address.path == 'blank';
    final next = isEmpty ? null : address;
    if (next == _address.value) return;
    _address.value = next;
    _load.moved(next);
  }

  @override
  void onFinished() => _load.finished();

  @override
  void onFailed(String reason) => _load.failed(shortened(reason, 200));

  @override
  void onTitle(String title) => _title = shortened(title, 300);

  @override
  bool onDialog(String text) {
    if (_isShown) return true;
    _news.tell(WebNewsKind.dialog, text);
    return false;
  }

  @override
  bool onFileChooser() => _isShown;

  @override
  void onDownload(Uri? address, String name) {
    if (_load.isLoading && !_load.hasStarted) _load.dropped();
    _news.tell(WebNewsKind.download, name, address);
  }

  @override
  void onWindowAsked() => _windows.asked();

  @override
  bool onWindow(Uri? address) {
    _windows.arrived();
    if (_isShown) return true;
    _news.tell(WebNewsKind.window, '', address);
    return false;
  }

  @override
  void onCrashed() {
    if (_isClosed) return;
    _news.tellCrash();
    unawaited(close());
  }

  // Around the engine.

  EnginePage get _open {
    _throwIfClosed();
    return _page ?? (throw PageCalls.gone);
  }

  void _throwIfClosed() {
    if (_isClosed) throw PageCalls.gone;
  }

  Future<T> _work<T>(Future<T> Function() work) async {
    _working++;
    try {
      return await work();
    } finally {
      _working--;
      _lastUse = _clock.elapsed();
    }
  }
}
