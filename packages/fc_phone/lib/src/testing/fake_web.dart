import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../phone/phone_error.dart';
import '../phone/pictures.dart';
import '../phone/web_view.dart';
import 'fake_control.dart';
import 'fake_sign_ins.dart';

/// What a test says is at an address.
final class FakePage {
  const FakePage({this.title = '', this.run, this.runInPage, this.redirect});

  final String title;

  /// Answers [WebView.run].
  final Object? Function(String body, Map<String, Object?> arguments)? run;

  /// Answers [WebView.runInPage].
  final Object? Function(String body)? runInPage;

  /// Where the page sends the visitor on.
  final Uri? redirect;
}

/// Web views that load what a test put into [pages].
final class FakeWebViews implements WebViews {
  FakeWebViews(this._control);

  final FakeControl _control;

  /// By address. An unknown one gives an empty page.
  final Map<String, FakePage> pages = {};
  final List<FakeWebView> opened = [];

  /// How often everything was forgotten.
  int forgotten = 0;

  @override
  late final FakeWebCookies cookies = FakeWebCookies(_control);

  @override
  late final FakeSignInShelf signIns = FakeSignInShelf(_control);

  @override
  Future<WebView> open({
    required Future<bool> Function(Uri address) allows,
    required Uri proxy,
    Set<String> homeHosts = const {},
    String? Function(String question)? answers,
  }) async {
    await _control.enter('webViews.open');
    final view = FakeWebView._(
      this,
      _control,
      allows,
      proxy,
      homeHosts,
      answers,
    );
    opened.add(view);
    return view;
  }

  @override
  Stream<void> get memoryWarnings => _memoryWarnings.stream;

  /// The system is short of memory.
  void warnAboutMemory() => _memoryWarnings.add(null);

  final StreamController<void> _memoryWarnings = StreamController.broadcast(
    sync: true,
  );

  @override
  Future<void> forget() async {
    _endings.add(null);
    await _control.enter('webViews.forget');
    forgotten++;
    for (final view in opened.where((view) => !view.isClosed).toList()) {
      view.report(const WebNews(WebNewsKind.crashed, ''));
      await view.close();
    }
    cookies.clear();
    signIns.clear();
  }

  @override
  Stream<void> get endings => _endings.stream;
  final StreamController<void> _endings = StreamController.broadcast(
    sync: true,
  );
}

final class FakeWebView implements WebView {
  FakeWebView._(
    this._views,
    this._control,
    this._allows,
    this.proxy,
    this.homeHosts,
    this._answers,
  );

  final FakeWebViews _views;
  final FakeControl _control;

  /// What the page was told to load through.
  final Uri proxy;

  /// Which hosts at home it was told to let through.
  final Set<String> homeHosts;
  final Future<bool> Function(Uri address) _allows;
  final String? Function(String question)? _answers;
  final List<Uri> history = [];
  final List<Uri> _ahead = [];
  PageDress worn = const PageDress();
  List<String> startScripts = const [];

  final List<({double x, double y})> taps = [];
  final StreamController<WebNews> _news = StreamController.broadcast(
    sync: true,
  );
  final StreamController<Uri> _visits = StreamController.broadcast(sync: true);
  bool isClosed = false;

  FakePage get _page => _views.pages['$address'] ?? const FakePage();

  @override
  Uri? get address => history.lastOrNull;

  @override
  String get title => _page.title;

  @override
  Stream<WebNews> get news => _news.stream;

  @override
  Stream<Uri> get visits => _visits.stream;

  /// The page goes somewhere by itself, or with the user.
  void move(Uri address) {
    history.add(address);
    _visits.add(address);
  }

  /// What a script of the page hears that asks the user [question]. Null when
  /// it is not one of ours.
  String? ask(String question) => _answers?.call(question);

  /// What the page does by itself: a dialog, a download, a crash.
  void report(WebNews news) => _news.add(news);

  @override
  Future<void> go(
    Uri address, {
    Duration timeout = const Duration(seconds: 30),
    CancelToken? cancel,
  }) async {
    await _control.enter(
      'webView.go',
      arguments: {'address': address},
      cancel: cancel,
    );
    _checkOpen();
    var next = address;
    for (var hop = 0; hop < 10; hop++) {
      if (!await _allows(next)) {
        _news.add(WebNews(WebNewsKind.refused, '$next', address: next));
        return;
      }
      final redirect = _views.pages['$next']?.redirect;
      if (redirect == null) break;
      next = redirect;
    }
    _ahead.clear();
    move(next);
  }

  @override
  Future<bool> back() async {
    await _control.enter('webView.back');
    _checkOpen();
    if (history.length < 2) return false;
    _ahead.add(history.removeLast());
    return true;
  }

  @override
  Future<bool> forward() async {
    await _control.enter('webView.forward');
    _checkOpen();
    if (_ahead.isEmpty) return false;
    history.add(_ahead.removeLast());
    return true;
  }

  @override
  String get userAgent => worn.userAgent ?? normalAgent;

  /// That of the normal browser of the phone.
  static const String normalAgent =
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/145.0.0.0 Mobile Safari/537.36';

  @override
  Future<void> dress(PageDress dress) async {
    await _control.enter('webView.dress');
    _checkOpen();
    history.clear();
    _ahead.clear();
    worn = dress;
  }

  @override
  Future<Object?> runInPage(
    String body, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    await _control.enter('webView.runInPage', arguments: {'body': body});
    _checkOpen();
    return _page.runInPage?.call(body);
  }

  @override
  Future<void> startWith(List<String> scripts) async {
    await _control.enter('webView.startWith', arguments: {'scripts': scripts});
    _checkOpen();
    startScripts = scripts;
  }

  @override
  Future<List<WebCookie>> cookies() async {
    await _control.enter('webView.cookies');
    _checkOpen();
    return address == null ? const [] : _views.cookies.of(address!);
  }

  @override
  Future<bool> setCookie(WebCookie cookie) async {
    await _control.enter('webView.setCookie');
    _checkOpen();
    return address != null && await _views.cookies.set(address!, cookie);
  }

  @override
  Future<void> deleteCookie(WebCookie cookie) async {
    await _control.enter('webView.deleteCookie');
    _checkOpen();
    if (address != null) await _views.cookies.delete(address!, cookie);
  }

  @override
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    await _control.enter(
      'webView.run',
      arguments: {'body': body, 'arguments': arguments},
    );
    _checkOpen();
    return _page.run?.call(body, arguments);
  }

  @override
  Future<void> tap(double x, double y) async {
    await _control.enter('webView.tap', arguments: {'x': x, 'y': y});
    _checkOpen();
    taps.add((x: x, y: y));
  }

  @override
  Future<void> settled({Duration timeout = const Duration(seconds: 5)}) async {
    await _control.enter('webView.settled');
    _checkOpen();
  }

  @override
  Future<PhoneFile> picture({
    bool isWholePage = false,
    int maxSize = 1600,
    PagePart? part,
  }) async {
    await _control.enter(
      'webView.picture',
      arguments: {'isWholePage': isWholePage, 'part': part},
    );
    _checkOpen();
    return _control.file(
      const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
      name: 'page.png',
      mimeType: 'image/png',
      width: 800,
      height: 600,
    );
  }

  /// Whether the user finishes what they are asked to do.
  bool userContinues = true;

  @override
  Future<bool> letUserContinue({
    required String askedBy,
    required String reason,
    CancelToken? cancel,
  }) async {
    await _control.enter(
      'webView.letUserContinue',
      arguments: {'askedBy': askedBy, 'reason': reason},
      cancel: cancel,
    );
    _checkOpen();
    return userContinues;
  }

  @override
  Future<void> close() async {
    await _control.enter('webView.close');
    isClosed = true;
    unawaited(_news.close());
    unawaited(_visits.close());
  }

  void _checkOpen() {
    if (isClosed) throw const PhoneFailed('The page is closed.');
  }
}
