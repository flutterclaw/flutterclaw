import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart'
    show FakePhone, FakeSignInShelf, FakeWebView;
import 'package:test/test.dart';

/// Whether Node and Playwright are installed. Without them the tests against a
/// real browser are skipped.
final bool hasChromium = () {
  try {
    return Process.runSync('node', [
          '-e',
          "require.resolve('playwright')",
        ]).exitCode ==
        0;
  } on ProcessException {
    return false;
  }
}();

const String skipReason = 'needs Node with Playwright and Chromium';

/// A real Chromium behind the contract of [WebViews].
///
/// All pages come from [server], whatever their host is called; it finds the
/// host in the header `x-host`.
final class Chromium implements WebViews {
  Chromium._(
    this._process,
    this.server, {
    required this.isIsolated,
    required this.isShared,
  });

  static Future<Chromium> start({
    bool isIsolated = true,
    bool isShared = false,
    bool asksForAddresses = false,
  }) async {
    final server = await TestSite.start();
    final process = await Process.start('node', [
      'test/tools/web/chromium/browser.cjs',
    ]);
    final chromium = Chromium._(
      process,
      server,
      isIsolated: isIsolated,
      isShared: isShared,
    ).._asksForAddresses = asksForAddresses;
    process.stderr
        .transform(utf8.decoder)
        .listen((text) => stderr.write('[chromium] $text'));
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(chromium._hear);
    await chromium._ready.future;
    return chromium;
  }

  final Process _process;
  final TestSite server;
  final bool isIsolated;

  /// Whether all pages have the same cookies and storage, as on a phone.
  /// Otherwise the pages of one test know nothing of those of another.
  final bool isShared;
  bool _asksForAddresses = false;
  final Completer<void> _ready = Completer();
  final Map<int, Completer<Object?>> _waiting = {};
  final List<ChromiumPage> pages = [];
  final StreamController<void> _memory = StreamController.broadcast();
  int _next = 0;

  void _hear(String line) {
    final message = jsonDecode(line) as JsonMap;
    switch (message['event']) {
      case 'ready':
        _ready.complete();
      case 'allows':
        unawaited(_allow(message));
      case 'asks':
        final page = pages[message.requireInt('page')];
        final answer = page._answers?.call(message.requireStr('text'));
        if (answer == null) {
          page._news.add(
            WebNews(WebNewsKind.dialog, message.requireStr('text')),
          );
        }
        _process.stdin.writeln(
          jsonEncode({'op': 'answer', 'ask': message['ask'], 'value': answer}),
        );
      case 'at':
        final page = pages[message.requireInt('page')];
        final address = page._address = Uri.parse(
          message.requireStr('address'),
        );
        if (!page.isClosed) page._visits.add(address);
      case 'news':
        final page = pages[message.requireInt('page')];
        final address = message.text('address');
        page._news.add(
          WebNews(
            WebNewsKind.values.byName(message.requireStr('kind')),
            message.str('text') ?? '',
            address: address == null ? null : Uri.parse(address),
          ),
        );
      default:
        final waiting = _waiting.remove(message.requireInt('id'))!;
        final error = message.str('error');
        if (error == null) {
          waiting.complete(message['result']);
        } else {
          waiting.completeError(PhoneFailed(error));
        }
    }
  }

  Future<void> _allow(JsonMap message) async {
    final page = pages[message.requireInt('page')];
    final address = Uri.parse(message.requireStr('address'));
    final isAllowed = await page._allows(address);
    if (!isAllowed) {
      page._news.add(
        WebNews(WebNewsKind.refused, '$address', address: address),
      );
    }
    _process.stdin.writeln(
      jsonEncode({'op': 'answer', 'ask': message['ask'], 'value': isAllowed}),
    );
  }

  Future<Object?> send(String op, JsonMap arguments) {
    final id = ++_next;
    final waiting = _waiting[id] = Completer<Object?>();
    _process.stdin.writeln(jsonEncode({...arguments, 'id': id, 'op': op}));
    return waiting.future;
  }

  @override
  Future<ChromiumPage> open({
    required Future<bool> Function(Uri address) allows,
    required Uri proxy,
    Set<String> homeHosts = const {},
    String? Function(String question)? answers,
  }) async {
    final page = ChromiumPage._(this, pages.length, allows, answers);
    pages.add(page);
    await page._send('open', {
      'isolated': isIsolated,
      'shared': isShared,
      'origin': server.origin,
      'checks': _asksForAddresses,
    });
    return page;
  }

  /// A page for tests of the script alone.
  Future<ChromiumPage> blank() =>
      open(allows: (_) async => true, proxy: Uri.parse('http://127.0.0.1:1'));

  @override
  Stream<void> get memoryWarnings => _memory.stream;

  void warnAboutMemory() => _memory.add(null);

  @override
  late final ChromiumCookies cookies = ChromiumCookies(this);

  @override
  final FakeSignInShelf signIns = FakePhone().webViews!.signIns;

  @override
  Stream<void> get endings => const Stream.empty();

  @override
  Future<void> forget() async {}

  /// Leaves nothing of cookies and storage. The pages must be closed.
  Future<void> loseAll() => send('loseAll', const {});

  Future<void> stop() async {
    unawaited(_memory.close());
    await _process.stdin.close();
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await server.stop();
  }
}

/// Those of the pages that share them.
final class ChromiumCookies implements WebCookies {
  ChromiumCookies(this._chromium);

  final Chromium _chromium;

  @override
  Future<List<WebCookie>> of(Uri page) async => [
    for (final it
        in (await _chromium.send('cookiesOf', {'address': '$page'}))!
            as List<Object?>)
      if (it case final JsonMap it)
        WebCookie(
          name: it.requireStr('name'),
          value: it.str('value') ?? '',
          domain: switch (it.requireStr('domain')) {
            final domain when domain.startsWith('.') => domain.substring(1),
            _ => null,
          },
          path: it.str('path') ?? '/',
          expires: switch (it.number('expires')) {
            final time? when time > 0 => DateTime.fromMillisecondsSinceEpoch(
              (time * 1000).round(),
              isUtc: true,
            ),
            _ => null,
          },
          isSecure: it.flag('secure'),
          isHttpOnly: it.flag('httpOnly'),
          sameSite: SameSite.values
              .asNameMap()[it.str('sameSite')?.toLowerCase()],
        ),
  ];

  static String _domainOf(Uri page, WebCookie cookie) =>
      cookie.domain == null ? page.host : '.${cookie.domain}';

  @override
  Future<bool> set(Uri page, WebCookie cookie) async {
    await _chromium.send('putCookie', {
      'cookie': {
        'name': cookie.name,
        'value': cookie.value,
        'domain': _domainOf(page, cookie),
        'path': cookie.path,
        'expires': switch (cookie.expires) {
          final time? => time.millisecondsSinceEpoch / 1000,
          null => -1,
        },
        'secure': cookie.isSecure,
        'httpOnly': cookie.isHttpOnly,
        'sameSite': ?switch (cookie.sameSite) {
          SameSite.none => 'None',
          SameSite.lax => 'Lax',
          SameSite.strict => 'Strict',
          null => null,
        },
      },
    });
    return true;
  }

  @override
  Future<void> delete(Uri page, WebCookie cookie) =>
      _chromium.send('dropCookie', {
        'name': cookie.name,
        'domain': _domainOf(page, cookie),
        'path': cookie.path,
      });
}

final class ChromiumPage implements WebView {
  ChromiumPage._(this._chromium, this._id, this._allows, this._answers);

  final Chromium _chromium;
  final int _id;
  final Future<bool> Function(Uri address) _allows;
  final String? Function(String question)? _answers;
  final StreamController<WebNews> _news = StreamController.broadcast(
    sync: true,
  );
  final StreamController<Uri> _visits = StreamController.broadcast(sync: true);
  Uri? _address;
  String _title = '';
  bool isClosed = false;
  bool userContinues = true;

  /// What the user does with the page when it is shown to them.
  Future<void> Function()? whileUserIsThere;
  final List<String> reasons = [];

  Future<Object?> _send(String op, [JsonMap arguments = const {}]) {
    if (isClosed) throw const PhoneFailed('The page is closed.');
    return _chromium.send(op, {...arguments, 'page': _id});
  }

  Future<void> _look() async {
    final state = await _send('state') as JsonMap?;
    _title = state!.str('title') ?? '';
  }

  @override
  Uri? get address => _address;

  @override
  String get title => _title;

  @override
  Stream<WebNews> get news => _news.stream;

  @override
  Stream<Uri> get visits => _visits.stream;

  @override
  Future<void> go(
    Uri address, {
    Duration timeout = const Duration(seconds: 30),
    CancelToken? cancel,
  }) async {
    final work = _send('go', {
      'address': '$address',
      'timeout': timeout.inMilliseconds,
    });
    await (cancel == null ? work : cancel.race(work));
    await _look();
  }

  /// Shows [html] as if it came from a server.
  Future<void> show(String html, {String host = 'site.test'}) {
    _chromium.server.pages['/'] = html;
    return go(Uri.parse('https://$host/'));
  }

  @override
  Future<bool> back() async {
    final went = await _send('back') as bool?;
    await _look();
    return went!;
  }

  @override
  Future<bool> forward() async {
    final went = await _send('forward') as bool?;
    await _look();
    return went!;
  }

  @override
  String get userAgent => _worn.userAgent ?? FakeWebView.normalAgent;
  PageDress _worn = const PageDress();

  @override
  Future<void> dress(PageDress dress) async {
    _worn = dress;
    _address = null;
    await _send('dress', {
      'agent': userAgent,
      'width': dress.width,
      'height': dress.height,
      'blocked': [for (final loads in dress.blocked) loads.name],
    });
  }

  @override
  Future<Object?> runInPage(
    String body, {
    Duration timeout = const Duration(seconds: 30),
  }) => _send('run', {'body': body, 'args': const {}, 'inPage': true});

  @override
  Future<void> startWith(List<String> scripts) =>
      _send('startWith', {'scripts': scripts});

  @override
  Future<List<WebCookie>> cookies() async => [
    for (final it in (await _send('cookies'))! as List<Object?>)
      if (it case final JsonMap it)
        WebCookie(
          name: it.requireStr('name'),
          value: it.str('value') ?? '',
          domain: it.str('domain'),
          path: it.str('path') ?? '/',
          isSecure: it.flag('secure'),
          isHttpOnly: it.flag('httpOnly'),
        ),
  ];

  @override
  Future<bool> setCookie(WebCookie cookie) async {
    await _send('setCookie', {
      'name': cookie.name,
      'value': cookie.value,
      'domain': cookie.domain ?? address!.host,
      'path': cookie.path,
      'expires': cookie.expires == null
          ? -1
          : cookie.expires!.millisecondsSinceEpoch ~/ 1000,
      'secure': cookie.isSecure,
      'httpOnly': cookie.isHttpOnly,
    });
    return true;
  }

  @override
  Future<void> deleteCookie(WebCookie cookie) =>
      _send('deleteCookie', {'name': cookie.name});

  @override
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 15),
  }) => _send('run', {'body': body, 'args': arguments});

  @override
  Future<void> tap(double x, double y) => _send('tap', {'x': x, 'y': y});

  /// As [tap] where the system has no touch for apps: a script sends the events
  /// of one, and the page can see that.
  Future<void> tapByScript(double x, double y) => run(
    '''
const hit = document.elementFromPoint(x, y);
const send = (type, name) => hit.dispatchEvent(new window[type](name, {
  bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y,
}));
send('PointerEvent', 'pointerdown');
send('TouchEvent', 'touchstart');
send('PointerEvent', 'pointerup');
send('TouchEvent', 'touchend');
send('MouseEvent', 'mousedown');
send('MouseEvent', 'mouseup');
hit.click();''',
    arguments: {'x': x, 'y': y},
  );

  @override
  Future<void> settled({Duration timeout = const Duration(seconds: 5)}) async {
    await _send('settled');
    await _look();
  }

  @override
  Future<PhoneFile> picture({
    bool isWholePage = false,
    int maxSize = 1600,
    PagePart? part,
  }) async {
    final directory = Directory.systemTemp.createTempSync('fc_page');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/page.png';
    await _send('picture', {
      'whole': isWholePage,
      'path': path,
      if (part != null)
        'clip': {
          'x': part.left,
          'y': part.top,
          'width': part.width,
          'height': part.height,
        },
    });
    return PhoneFile(path: path, mimeType: 'image/png');
  }

  @override
  Future<bool> letUserContinue({
    required String askedBy,
    required String reason,
    CancelToken? cancel,
  }) async {
    reasons.add('$askedBy: $reason');
    await whileUserIsThere?.call();
    return userContinues;
  }

  Future<Object?> evaluate(String script) =>
      _send('evaluate', {'script': script});

  /// Role and name of everything Chromium offers to a screen reader.
  Future<List<({String role, String name})>> accessibility() async => [
    for (final node in (await _send('accessibility'))! as List<Object?>)
      if (node case final JsonMap node)
        (role: node.requireStr('role'), name: node.requireStr('name')),
  ];

  @override
  Future<void> close() async {
    if (isClosed) return;
    await _send('close');
    isClosed = true;
    unawaited(_news.close());
    unawaited(_visits.close());
  }
}

/// Serves the pages of a test, whatever host they are asked for.
final class TestSite {
  TestSite._(this._server);

  static Future<TestSite> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final site = TestSite._(server);
    server.listen(site._answer);
    return site;
  }

  final HttpServer _server;

  /// HTML by path, or by host and path. Anything else is not found.
  final Map<String, String> pages = {};

  /// Where a path leads, by path.
  final Map<String, String> redirects = {};

  /// HTML by host and path, for the cookies that came along.
  final Map<String, String Function(String cookies)> members = {};

  /// What a page sets, by host and path.
  final Map<String, List<String>> cookies = {};

  /// Paths that are sent as a file.
  final Set<String> downloads = {};

  /// Such as `POST site.test/order name=Ana`.
  final List<String> requests = [];

  String get origin => 'http://127.0.0.1:${_server.port}';

  Future<void> _answer(HttpRequest request) async {
    final host = request.headers.value('x-host') ?? '';
    final path = request.uri.path;
    final body = await utf8.decodeStream(request);
    requests.add(
      '${request.method} $host${request.uri}${body.isEmpty ? '' : ' $body'}',
    );
    final response = request.response;
    final redirect = redirects[path];
    final page =
        members['$host$path']?.call(request.headers.value('cookie') ?? '') ??
        pages['$host$path'] ??
        pages[path];
    for (final cookie in cookies['$host$path'] ?? const <String>[]) {
      response.headers.add('set-cookie', cookie);
    }
    if (redirect != null) {
      response
        ..statusCode = 302
        ..headers.set('location', redirect);
    } else if (downloads.contains(path)) {
      response
        ..headers.contentType = ContentType.binary
        ..headers.set('content-disposition', 'attachment; filename="a.bin"')
        ..write('data');
    } else if (page == null) {
      response
        ..statusCode = 404
        ..headers.contentType = ContentType.html
        ..write('<h1>Not found</h1>');
    } else {
      response
        ..headers.contentType = ContentType.html
        ..write(page);
    }
    await response.close();
  }

  Future<void> stop() => _server.close(force: true);
}
