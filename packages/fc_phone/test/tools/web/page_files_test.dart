import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/testing.dart' show TestCertificate;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'tool_kit.dart';

const String _key = 'session=s3cret-value';

/// Files that a page links to, got as the browser would.
void main() {
  late HttpServer server;
  late ToolKit kit;
  late Map<String, void Function(HttpResponse response)> files;
  late List<({String at, String? cookie, String? referer, String? agent})>
  asked;
  late JsonMap facts;
  late Uri page;

  Uri at(String path, {String host = 'shop.example.com'}) =>
      Uri.parse('https://$host:${server.port}$path');
  String site(Uri address) => '${address.host}:${address.port}';

  setUp(() async {
    files = {
      '/may.pdf': (response) => response
        ..headers.contentType = ContentType('application', 'pdf')
        ..write('%PDF-1.7 May'),
    };
    asked = [];
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      TestCertificate.server(),
    );
    server.listen((request) {
      final HttpRequest(:headers, :uri, :response) = request;
      asked.add((
        at: '${headers.host}${uri.path}',
        cookie: headers.value('cookie'),
        referer: headers.value('referer'),
        agent: headers.value('user-agent'),
      ));
      final file = files[uri.path];
      file == null ? response.statusCode = 404 : file(response);
      response.close().ignore();
    });
    kit = ToolKit(
      browserTools(
        addresses: WebAddresses(
          lookup: (host) async => [
            InternetAddress(
              host == 'home.example.com' ? '192.168.1.1' : '93.184.216.34',
            ),
          ],
        ),
        // Every name stands for the server of this test.
        http: SafeHttp(
          resolve: (host) async => [InternetAddress.loopbackIPv4],
          isPublic: (address) => true,
          securityContext: TestCertificate.client(),
        ),
      ),
    );
    addTearDown(() => server.close(force: true));
    page = at('/bills?account=7#top');
    facts = {};
    kit.phone.webViews!.pages['$page'] = FakePage(
      run: (_, arguments) => switch (arguments['op']) {
        'look' => {'role': 'link', 'name': 'Invoice May', ...facts},
        _ => {'text': '[e1] link "Invoice May"', 'next': 2},
      },
    );
    await kit.ok('browser_navigate', {'url': '$page'});
  });

  FakeWebView view() => kit.phone.webViews!.opened.last;
  Future<void> signIn(Uri where, String name, {String path = '/'}) => kit
      .phone
      .webViews!
      .cookies
      .set(where, WebCookie(name: name, value: 's3cret-value', path: path));
  void leadsTo(Uri address, {String name = 'Invoice May'}) =>
      facts = {'link': '$address', 'linkText': '$address', 'name': name};
  JsonMap wish({String? ref = 'e1', String? path, Uri? of}) => {
    'site': site(of ?? page),
    'ref': ?ref,
    'path': ?path,
  };
  String saved(String path) =>
      File('${kit.workspace.path}/$path').readAsStringSync();

  test('saves what a link leads to, signed in as the browser is', () async {
    await signIn(page, 'session');
    await signIn(page, 'admin', path: '/admin');
    leadsTo(at('/may.pdf'));
    final text = await kit.ok('browser_download', wish());
    expect(text, contains('downloads/may.pdf'));
    expect(text, isNot(contains('s3cret')));
    expect(saved('downloads/may.pdf'), '%PDF-1.7 May');
    final request = asked.single;
    expect(request.cookie, _key);
    expect(request.referer, '${at('/bills?account=7')}');
    expect(request.agent, FakeWebView.normalAgent);

    final again = await kit.ok('browser_download', wish());
    expect(again, contains('downloads/may-2.pdf'));
  });

  test('takes a link that is marked as a download', () async {
    facts = {'file': '${at('/may.pdf')}', 'isDownload': true};
    await kit.ok('browser_download', wish(path: 'bills/may.pdf'));
    expect(saved('bills/may.pdf'), '%PDF-1.7 May');
  });

  test('takes the file that the page has just offered', () async {
    final nothing = await kit.refused('browser_download', wish(ref: null));
    expect(nothing, contains('offered no file'));
    view().report(
      WebNews(WebNewsKind.download, 'may.pdf', address: at('/may.pdf')),
    );
    final card = await kit.card('browser_download', wish(ref: null));
    expect(card.facts.content, contains('File: “may.pdf”'));
    await kit.ok('browser_download', wish(ref: null));
    expect(saved('downloads/may.pdf'), '%PDF-1.7 May');
  });

  test('says so when no page is open', () async {
    final other = ToolKit(browserTools());
    final card = await other.card('browser_download', wish());
    expect(card.obstacle, contains('browser_navigate'));
  });

  test('does not take an address that the agent has named itself', () async {
    // A file leaves the page that was open.
    final visits = view().visits.listen(
      (_) => view().report(
        WebNews(WebNewsKind.download, 'may.pdf', address: at('/may.pdf')),
      ),
    );
    addTearDown(visits.cancel);
    final text = await kit.ok('browser_navigate', {'url': '$page'});
    expect(text, contains('web_download'));
    expect(text, isNot(contains('browser_download')));
    await kit.refused('browser_download', wish(ref: null));
    expect(asked, isEmpty);
  });

  test('asks for the cookies again at each redirect', () async {
    final store = at('/files/x.pdf', host: 'store.example.com');
    files['/may.pdf'] = (response) => response
      ..statusCode = 302
      ..headers.set('location', '$store');
    files['/files/x.pdf'] = files['/other.pdf'] = (response) =>
        response.write('%PDF-1.7 May');
    await signIn(page, 'session');
    leadsTo(at('/may.pdf'));
    await kit.ok('browser_download', wish());
    expect(asked.map((it) => it.cookie), [_key, null]);
    expect(asked.last.referer, '${at('/')}');

    asked.clear();
    await signIn(store, 'store');
    await kit.ok('browser_download', wish());
    expect(asked.map((it) => it.cookie), [_key, 'store=s3cret-value']);
  });

  test('goes nowhere but to public servers, and only with https', () async {
    for (final address in [
      at('/may.pdf', host: 'home.example.com'),
      Uri.parse('http://shop.example.com/may.pdf'),
      Uri.parse('blob:https://shop.example.com/1-2'),
      Uri.parse('https://ana:pw@shop.example.com/may.pdf'),
    ]) {
      leadsTo(address);
      await kit.refused('browser_download', wish());
      expect(asked, isEmpty, reason: '$address');
      final card = await kit.card('browser_download', wish());
      expect(card.obstacle, isNotNull, reason: '$address');
      files['/away'] = (response) => response
        ..statusCode = 302
        ..headers.set('location', '$address');
      leadsTo(at('/away'));
      await kit.refused('browser_download', wish());
      expect(asked.map((it) => it.at), ['${page.host}/away']);
      asked.clear();
    }
  });

  test('says when a page comes instead of the file', () async {
    files['/may.pdf'] = (response) => response
      ..headers.contentType = ContentType.html
      ..write('<!doctype html><title>Sign in</title>');
    await signIn(page, 'session');
    leadsTo(at('/may.pdf'));
    final text = await kit.refused('browser_download', wish());
    expect(text, allOf(contains('sign-in'), contains('browser_ask_user')));
    expect(text, isNot(contains('s3cret')));
    expect(Directory('${kit.workspace.path}/downloads').existsSync(), isFalse);

    files['/may.pdf'] = (response) => response
      ..headers.contentType = ContentType.html
      ..headers.set('content-disposition', 'attachment; filename=may.html')
      ..write('<!doctype html>Invoice');
    await kit.ok('browser_download', wish());
  });

  test('gets no more than mobile data should', () async {
    files['/may.pdf'] = (response) =>
        response.add(List.filled(11 * 1024 * 1024, 37));
    kit.phone.state = const PhoneReadings(
      network: PhoneNetwork.cellular,
      isMetered: true,
    );
    leadsTo(at('/may.pdf'));
    expect(
      await kit.refused('browser_download', wish()),
      contains('mobile data'),
    );
  });

  group('The card', () {
    test('has the name, the address and the site', () async {
      leadsTo(at('/may.pdf?token=abcdefgh'));
      final card = await kit.card('browser_download', wish(path: 'may.pdf'));
      expect(card.facts.site, site(page));
      expect(card.facts.content!.split('\n'), [
        'File: “Invoice May”',
        'Address: ${at('/may.pdf')}?token=[redacted]',
        'Save as: may.pdf',
      ]);
      expect(card.scope, 'save ${site(page)}');
      expect(card.obstacle, isNull);
    });

    test('offers nothing for good where more can happen', () async {
      Future<String?> scope(Uri address, String name) async {
        leadsTo(address, name: name);
        return (await kit.card('browser_download', wish())).scope;
      }

      expect(await scope(at('/may.pdf'), 'Invoice'), isNotNull);
      expect(await scope(at('/may.pdf'), 'Pay now'), isNull);
      expect(await scope(at('/may.pdf'), 'Sign out'), isNull);
      expect(
        await scope(at('/may.pdf', host: 'store.example.com'), 'Invoice'),
        isNull,
      );
    });

    test('is for one address, whatever the page does then', () async {
      leadsTo(at('/may.pdf'));
      await kit.card('browser_download', wish(), id: 'c1');
      leadsTo(at('/delete'));
      final result = await kit.call('browser_download', wish(), id: 'c1');
      expect(result.isError, isTrue);
      expect(result.text, contains('asked'));
      expect(asked, isEmpty);
    });

    test('is not shown for a page of another site or a button', () async {
      leadsTo(at('/may.pdf'));
      final other = Uri.parse('https://bank.example.com');
      var card = await kit.card('browser_download', wish(of: other));
      expect(card.obstacle, contains('not from'));
      await kit.refused('browser_download', wish(of: other));
      facts = {'role': 'button'};
      card = await kit.card('browser_download', wish());
      expect(card.obstacle, contains('browser_click'));
      expect(asked, isEmpty);
    });
  });

  group('In a routine', () {
    Future<ToolResult> save() =>
        kit.call('browser_download', wish(), by: Principal.system);

    test('nothing is done that may pay or sign out', () async {
      leadsTo(at('/may.pdf'), name: 'Log out');
      final result = await save();
      expect(result.isError, isTrue);
      expect(asked, isEmpty);
    });

    test('only the site that was allowed knows the user', () async {
      final store = at('/may.pdf', host: 'store.example.com');
      await signIn(store, 'store');
      await signIn(page, 'session');
      leadsTo(store);
      expect((await save()).isError, isFalse);
      leadsTo(at('/may.pdf'));
      expect((await save()).isError, isFalse);
      expect(asked.map((it) => it.cookie), [null, _key]);
    });
  });
}
