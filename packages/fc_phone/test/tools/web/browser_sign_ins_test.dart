import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'tool_kit.dart';

/// Marks all that nobody may see.
const String _secret = 'hidden-9f3a';

/// What the page keeps, by host, as its script answers.
Object? _page(String host, String body, Map<String, Object?> arguments) {
  final args = arguments['args'] as Map<String, Object?>?;
  return switch (arguments['op']) {
    'snapshot' => {'text': '"Hello"\n', 'next': 2, 'title': 'T'},
    'storage' when args?['isAll'] == true => {
      'origin': 'https://$host',
      'items': [
        if (host == 'shop.test') ['basket', '$_secret-kept'],
      ],
    },
    'storage' => {'text': '', 'count': 1},
    _ => {'stale': true},
  };
}

ToolKit _kit() {
  final kit = ToolKit(
    browserTools(
      addresses: WebAddresses(
        lookup: (_) async => [InternetAddress('93.184.216.34')],
      ),
    ),
  );
  final pages = kit.phone.webViews!.pages;
  for (final host in ['shop.test', 'plain.test']) {
    pages['https://$host'] = pages['https://$host/'] = FakePage(
      run: (body, arguments) => _page(host, body, arguments),
    );
  }
  return kit;
}

Future<void> _put(
  ToolKit kit,
  String address,
  String name, {
  String? domain,
  String path = '/',
  DateTime? expires,
}) => kit.phone.webViews!.cookies.set(
  Uri.parse(address),
  WebCookie(
    name: name,
    value: '$_secret-$name',
    domain: domain,
    path: path,
    expires: expires,
    isSecure: true,
    isHttpOnly: true,
    sameSite: SameSite.lax,
  ),
);

ManualClock _time(ToolKit kit) => kit.phone.time as ManualClock;

Set<String> _names(ToolKit kit) => {
  for (final it in kit.phone.webViews!.cookies.all) it.name,
};

const JsonMap _save = {'action': 'save', 'name': 'work'};
const JsonMap _load = {'action': 'load', 'name': 'work'};
const String _tool = 'browser_sign_ins';

void main() {
  test('saves what every site of the way there has set', () async {
    final kit = _kit();
    final views = kit.phone.webViews!;
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    // The user signs in at another host, below a path of its own.
    views.opened.single
      ..move(Uri.parse('https://id.other.test/realms/shop/login?code=1'))
      ..move(Uri.parse('https://shop.test/'));
    await _put(kit, 'https://shop.test/', 'member');
    await _put(kit, 'https://id.other.test/', 'realm', path: '/realms/shop');
    await _put(kit, 'https://never.test/', 'stranger');

    final answer = await kit.ok(_tool, _save);
    expect(answer, contains('shop.test'));
    expect(answer, contains('id.other.test'));
    expect(answer, isNot(contains('never.test')));

    final saved = (await views.signIns.read('work'))!;
    final byHost = {for (final site in saved.sites) site.host: site};
    expect(byHost.keys, {'shop.test', 'id.other.test'});
    expect(byHost['shop.test']!.storage, {'basket': '$_secret-kept'});
    expect(byHost['id.other.test']!.storage, isNull);
    final realm = byHost['id.other.test']!.cookies.single;
    expect((realm.name, realm.path), ('realm', '/realms/shop'));
    expect(realm.isHttpOnly && realm.isSecure, isTrue);
    expect(realm.sameSite, SameSite.lax);
  });

  test('a site is known after its page was closed, but only here', () async {
    final kit = _kit();
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await _put(kit, 'https://shop.test/', 'member');
    await kit.ok('browser_tabs', {'action': 'close', 'tab': 1});
    expect(await kit.ok(_tool, _save), contains('shop.test'));

    final elsewhere = await kit.call(_tool, _save, session: 's2');
    expect(elsewhere.isError, isTrue);
    expect(elsewhere.text, contains('no page was open in this chat'));
  });

  test('saves nothing when there is nothing', () async {
    final kit = _kit();
    expect(await kit.refused(_tool, _save), contains('Nothing was saved'));
    await kit.ok('browser_navigate', {'url': 'plain.test'});
    expect(await kit.refused(_tool, _save), contains('Nothing was saved'));
    expect(kit.phone.webViews!.signIns.saved, isEmpty);
  });

  test('a page that does not answer gives its cookies', () async {
    final kit = _kit();
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await _put(kit, 'https://shop.test/', 'member');
    kit.phone.fail('webView.run', const PhoneFailed('Stuck.'));
    expect(
      await kit.ok(_tool, _save),
      contains('Only the cookies of shop.test'),
    );
  });

  test('load puts back what was saved in place of what is there', () async {
    final kit = _kit();
    final views = kit.phone.webViews!;
    final now = kit.phone.time.now();
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await _put(kit, 'https://shop.test/', 'member', domain: 'shop.test');
    await _put(
      kit,
      'https://shop.test/',
      'short',
      expires: now.add(const Duration(hours: 1)),
    );
    final before = views.cookies.all.first;
    await kit.ok(_tool, _save);

    await _put(kit, 'https://shop.test/', 'another');
    await _put(kit, 'https://other.test/', 'other');
    await views.cookies.delete(Uri.parse('https://shop.test/'), before);
    _time(kit).advance(const Duration(hours: 2));
    final answer = await kit.ok(_tool, _load);
    expect(answer, contains('"work" is loaded: shop.test.'));
    expect(answer, contains('open them again'));
    expect(_names(kit), {'member', 'other'});
    final back = views.cookies.all.singleWhere((it) => it.name == 'member');
    expect((back.domain, back.path), ('shop.test', '/'));
    expect(back.value == before.value, isTrue);
    expect(back.isHttpOnly && back.isSecure, isTrue);

    expect(views.opened.single.startScripts, hasLength(1));
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    expect(views.opened.single.startScripts, isEmpty);
  });

  test('a new tab waits for the site as well', () async {
    final kit = _kit();
    final views = kit.phone.webViews!;
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await kit.ok(_tool, _save);
    await kit.ok(_tool, _load);
    await kit.ok('browser_navigate', {'url': 'plain.test', 'new_tab': true});
    expect(views.opened.last.startScripts, hasLength(1));
    await kit.ok('browser_navigate', {'url': 'shop.test', 'new_tab': true});
    for (final view in views.opened) {
      expect(view.startScripts, isEmpty);
    }
  });

  test('says when nothing of a sign-in is left', () async {
    final kit = _kit();
    final soon = kit.phone.time.now().add(const Duration(minutes: 1));
    await kit.ok('browser_navigate', {'url': 'plain.test'});
    await _put(kit, 'https://plain.test/', 'member', expires: soon);
    await kit.ok(_tool, _save);
    _time(kit).advance(const Duration(minutes: 2));
    final answer = await kit.ok(_tool, _load);
    expect(answer, contains('has ended'));
    expect(answer, isNot(contains('is loaded')));
  });

  test('says when the browser took only a part', () async {
    final kit = _kit();
    final views = kit.phone.webViews!;
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await _put(kit, 'https://shop.test/', 'member');
    await kit.ok(_tool, _save);
    views.cookies.refused.add('member');
    expect(await kit.ok(_tool, _load), contains('did not take 1'));
    kit.phone.fail('cookies.set', const PhoneFailed('$_secret!'));
    final broken = await kit.refused(_tool, _load);
    expect(broken, contains('only in part'));
    expect(broken, isNot(contains(_secret)));
  });

  test('nothing comes back after the user has signed out', () async {
    final kit = _kit();
    final views = kit.phone.webViews!;
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await _put(kit, 'https://shop.test/', 'member');
    await kit.ok(_tool, _save);
    final held = kit.phone.hold('cookies.delete');
    final loading = kit.call(_tool, _load);
    await pumpEventQueue();
    final leaving = views.forget();
    held.complete();
    expect((await loading).text, contains('signed out'));
    await leaving;
    expect(views.cookies.all, isEmpty);
    expect(await kit.ok(_tool, {'action': 'list'}), 'Nothing is saved.');
  });

  test('lists and deletes', () async {
    final kit = _kit();
    final views = kit.phone.webViews!;
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await kit.ok(_tool, _save);
    await kit.ok(_tool, {'action': 'save', 'name': 'old'});
    views.signIns.unreadable.add('old');
    final list = await kit.ok(_tool, {'action': 'list'});
    expect(list, matches(RegExp(r'work: shop\.test; saved \d{4}-\d\d-\d\d')));
    expect(list, contains('old: cannot be read any more'));

    await kit.ok(_tool, {'action': 'delete', 'name': 'old'});
    expect(views.signIns.saved.keys, ['work']);
    for (final action in ['delete', 'load']) {
      expect(
        await kit.refused(_tool, {'action': action, 'name': 'old'}),
        contains('Nothing is saved as "old"'),
      );
    }
  });

  test('a name can be that of a file and nothing else', () async {
    final kit = _kit();
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    for (final name in ['../x', 'a b', 'a/b', '.', 'é', 'a' * 51]) {
      expect(
        await kit.refused(_tool, {'action': 'save', 'name': name}),
        contains('"name" can have'),
      );
    }
    expect(await kit.refused(_tool, {'action': 'save'}), contains('name'));
  });

  test('no answer, error, card or log has a value', () async {
    final heard = StringBuffer();
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final logs = Logger.root.onRecord.listen(
      (it) => heard.writeln('${it.message} ${it.error}'),
    );
    addTearDown(() {
      Logger.root.level = level;
      return logs.cancel();
    });
    final kit = _kit();
    final control = kit.phone;
    await kit.ok('browser_navigate', {'url': 'shop.test'});
    await _put(kit, 'https://shop.test/', 'member');
    Future<void> tryAll() async {
      for (final action in ['save', 'list', 'load', 'delete', 'save']) {
        final arguments = {'action': action, 'name': 'work'};
        heard.writeln((await kit.card(_tool, arguments)).toString());
        heard.writeln((await kit.call(_tool, arguments)).text);
      }
    }

    await tryAll();
    const error = FormatException('$_secret-member', '$_secret-kept');
    for (final call in ['webView.run', 'webView.startWith']) {
      control.fail(call, error);
      await tryAll();
      control.heal(call);
    }
    expect('$heard', contains('shop.test'));
    expect('$heard', isNot(contains(_secret)));
    expect('$heard', isNot(contains('member')));
  });

  test('a cookie cannot say more than its fields', () {
    final signIns = SignIns.fromJson({
      'sites': [
        {
          'origin': 'https://shop.test',
          'cookies': [
            {'name': 'a', 'value': 'x; Domain=test'},
            {'name': 'b\r\nc', 'value': ''},
            {'name': 'd', 'value': '', 'path': '/;secure'},
            {'name': '', 'value': 'x'},
            {'name': '__Host-e', 'value': 'x'},
          ],
        },
        {'origin': 'file:///etc/passwd', 'cookies': <Object?>[]},
      ],
    });
    final cookie = signIns.sites.single.cookies.single;
    expect(cookie.name, '__Host-e');
    expect(cookie.isSecure, isTrue);
  });
}
