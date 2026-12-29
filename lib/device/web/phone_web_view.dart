import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../camera/temp_files.dart';
import '../error_kind.dart';
import 'engine_calls.dart';
import 'page_load.dart';
import 'page_news.dart';
import 'page_picture.dart';
import 'page_scripts.dart';
import 'shown_page.dart';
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
    this._patience = const Duration(seconds: 20),
    this._clock = const SystemClock(),
  }) : _lastUse = _clock.elapsed();

  final Future<bool> Function(Uri address) _allows;
  final ShowPage _show;
  final TemporaryFiles _files;
  final bool Function() _isOnScreen;
  final void Function(PhoneWebView view) _onClosed;
  final Duration _patience;
  final Clock _clock;

  final PageLoad _load = PageLoad();
  late final PageNews _news = PageNews(onTooMuch: onCrashed);
  final ValueNotifier<Uri?> _address = ValueNotifier(null);
  final Completer<void> _ended = Completer();
  EnginePage? _page;
  String _title = '';
  bool _isShown = false;
  bool _isClosed = false;
  int _working = 0;
  Duration _lastUse;

  /// How long nobody has done anything with it. Null while somebody does.
  Duration? get idleFor => _working > 0 ? null : _clock.elapsed() - _lastUse;

  void attach(EnginePage page) => _page = page;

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
  Future<bool> back() => _work(() async {
    final page = _open;
    _load.expect();
    if (!await askEngine(page.back)) {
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
  }) => _work(() async {
    try {
      return await _script(body, arguments, timeout);
    } on TimeoutException {
      // It would go on using the processor for as long as it is open.
      _log.info('A page hangs and is closed');
      onCrashed();
      await close();
      throw const PhoneFailed(
        'The page did not answer in time and was closed.',
      );
    }
  });

  Future<Object?> _script(
    String body,
    Map<String, Object?> arguments,
    Duration timeout,
  ) async {
    final page = _open;
    try {
      return await Future.any([
        page.run(body, arguments).timeout(timeout),
        _ended.future.then((_) => throw _gone),
      ]);
    } on ScriptFailed catch (error) {
      // The text can be one of the page, so it stays out of the message.
      _log.fine('A script failed on a page', kindOf(error));
      throw const PhoneFailed(
        'The page changed while it was being used. Look at it again.',
      );
    } on PhoneFailed {
      rethrow;
    } on Exception catch (error) {
      if (error is TimeoutException) rethrow;
      throw engineFailure(error);
    }
  }

  @override
  Future<void> tap(double x, double y) => _work(() async {
    _news.startOver();
    final hit = await _script(tapScript, {
      'x': x,
      'y': y,
    }, const Duration(seconds: 5));
    switch (hit) {
      case 'nothing':
        throw const PhoneFailed('There is nothing at that place.');
      case 'foreign':
        throw const PhoneFailed(
          'That part comes from another site and cannot be tapped here. Ask '
          'the user with browser_ask_user.',
        );
    }
  });

  @override
  Future<void> settled({Duration timeout = const Duration(seconds: 5)}) =>
      _work(() async {
        final clock = Stopwatch()..start();
        while (!_isClosed) {
          final left = timeout - clock.elapsed;
          if (left <= Duration.zero) break;
          if (!await _load.wait(left)) break;
          final most = timeout - clock.elapsed;
          if (_isClosed || most <= Duration.zero) break;
          try {
            await _script(settleScript, {
              'quiet': min(500, most.inMilliseconds),
              'most': most.inMilliseconds,
            }, most + const Duration(seconds: 1));
          } on PhoneFailed {
            // The document went away, and there is a new one to wait for.
            await Future<void>.delayed(const Duration(milliseconds: 50));
            continue;
          } on TimeoutException {
            break;
          }
          if (!_load.isLoading) return;
        }
        // Something announced itself and never came, such as an empty answer.
        if (!_isClosed && _load.isLoading) _load.dropped();
      });

  @override
  Future<PhoneFile> picture({bool isWholePage = false, int maxSize = 1600}) =>
      _work(
        () => takePicture(
          _open,
          isWholePage: isWholePage && !_isShown,
          maxSize: maxSize,
          files: _files,
          script: _script,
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
    if (_isShown) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'The user is looking at this page already.',
      );
    }
    _news.startOver();
    _isShown = true;
    final gone = Completer<void>();
    final end = CancelToken();
    final stopWithAgent = cancel?.onCancel(end.cancel);
    unawaited(_ended.future.then((_) => end.cancel()));
    try {
      final isDone = await _show(
        ShownPage(
          address: _address,
          askedBy: askedBy,
          reason: reason,
          view: () => page.view(onGone: gone.complete),
        ),
        end,
      );
      // The sheet slides away with the page in it. Until it is gone the agent
      // could not touch the page. If it was never built, nothing goes.
      await Future.any([gone.future, Future<void>.delayed(_slide)]);
      cancel?.throwIfCancelled();
      _throwIfClosed();
      return isDone;
    } finally {
      stopWithAgent?.call();
      _isShown = false;
    }
  });

  static const Duration _slide = Duration(seconds: 1);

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
  bool onWindow(Uri? address) {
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

  static const PhoneFailed _gone = PhoneFailed(
    'The page was closed. Open it again.',
  );

  EnginePage get _open {
    _throwIfClosed();
    return _page ?? (throw _gone);
  }

  void _throwIfClosed() {
    if (_isClosed) throw _gone;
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
