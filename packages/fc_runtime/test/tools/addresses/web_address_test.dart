import 'dart:math';

import 'package:fc_runtime/src/tools/addresses/address_finder.dart';
import 'package:fc_runtime/src/tools/addresses/web_address.dart';
import 'package:fc_runtime/src/tools/net/host_name.dart';
import 'package:test/test.dart';

String? _text(String url) => WebAddress.of(Uri.parse(url))?.text;

List<String> _found(String text, {bool onlyWithScheme = false}) {
  final found = <String>{};
  findAddresses(
    text,
    (url) => found.add(WebAddress.of(url)!.text),
    onlyWithScheme: onlyWithScheme,
  );
  return [...found];
}

void main() {
  test('names below one name belong to the same people', () {
    for (final (site, owner) in const [
      ('evil.test', 'evil.test'),
      ('main-street.a.evil.test:8080', 'evil.test'),
      ('shop.example.co.uk', 'example.co.uk'),
      ('news.example.de', 'example.de'),
      ('example.de', 'example.de'),
      ('ministry.gouv.fr', 'ministry.gouv.fr'),
      // These are the names of somebody, not a part of the ending.
      ('abc.io', 'abc.io'),
      ('main-street-5.abc.io', 'abc.io'),
      ('a.b.xyz.me:81', 'xyz.me'),
      ('10.0.0.7:81', '10.0.0.7'),
      ('[2001:db8::1]:81', '[2001:db8::1]'),
      ('localhost', 'localhost'),
    ]) {
      expect(ownerOf(site), owner);
    }
  });

  group('the same for a server is the same here:', () {
    const page = 'https://example.com/a/b?x=1&y=2';
    for (final other in [
      'http://example.com/a/b?x=1&y=2',
      'HTTPS://Example.COM/a/b?x=1&y=2',
      'https://example.com:443/a/b?x=1&y=2',
      'https://www.example.com/a/b?x=1&y=2',
      'https://example.com./a/b?x=1&y=2',
      'https://example.com/a/b/?x=1&y=2',
      'https://example.com/%61/b?x=1&y=2',
      'https://example.com/a.git?x=1',
    ]) {
      if (other.contains('.git')) {
        test(other, () => expect(_text(other), 'example.com/a?x=1'));
      } else {
        test(other, () => expect(_text(other), _text(page)));
      }
    }
  });

  group('what could carry a message stays different:', () {
    for (final other in [
      'https://example.com/A/b',
      'https://a.example.com/a/b',
      'https://example.com:8443/a/b',
      'https://me@example.com/a/b',
      'https://example.com/a/b#c',
      'https://example.com/a//b',
      'https://example.com/a/b?',
      'https://example.com/a%2Fb',
      'ftp://example.com/a/b',
    ]) {
      test(other, () {
        expect(_text(other), isNot(_text('https://example.com/a/b')));
      });
    }
  });

  test('the ends of an address are the pages above it', () {
    final address = WebAddress.of(
      Uri.parse('https://example.com/a/b?x=1&y=2#z'),
    )!;
    expect(
      [for (final end in address.ends) address.text.substring(0, end)],
      [
        'example.com/',
        'example.com/a',
        'example.com/a/b',
        'example.com/a/b?x=1',
        'example.com/a/b?x=1&y=2',
        'example.com/a/b?x=1&y=2#z',
      ],
    );
    expect(WebAddress.of(Uri.parse('mailto:me@example.com')), isNull);
  });

  test('pages of a list differ in one number', () {
    final numbers = AddressNumbers(Random(1));
    Set<int> pages(String url) => {
      ...numbers.ofPages(WebAddress.of(Uri.parse(url))!),
    };
    bool areOneList(String a, String b) =>
        pages(a).intersection(pages(b)).isNotEmpty;

    const second = 'https://example.com/list/2?size=50';
    expect(areOneList(second, 'https://example.com/list/13?size=50'), isTrue);
    expect(areOneList(second, 'https://example.com/list/2?size=100'), isTrue);
    expect(areOneList(second, 'https://example.com/list/3?size=51'), isFalse);
    expect(
      areOneList(second, 'https://example.com/list/1234?size=50'),
      isFalse,
    );
    expect(areOneList(second, 'https://example.com/lost/2?size=50'), isFalse);
    expect(areOneList(second, 'https://example.org/list/2?size=50'), isFalse);
    // Digits of a code are letters in truth.
    expect(
      areOneList('https://example.com/%E4%20', 'https://example.com/%E4%21'),
      isFalse,
    );
    // The host is no page number.
    expect(
      areOneList('https://a1.example.com/x', 'https://a2.example.com/x'),
      isFalse,
    );
  });

  test('numbers are those of the text and differ between processes', () {
    final address = WebAddress.of(Uri.parse('https://example.com/a'))!;
    final longer = WebAddress.of(Uri.parse('http://example.com/a/b'))!;
    final one = AddressNumbers(Random(1));
    expect(one.ofEnds(longer).take(2), one.ofEnds(address));
    expect(
      AddressNumbers(Random(2)).ofEnds(address),
      isNot(one.ofEnds(address)),
    );
  });

  group('addresses are found in', () {
    for (final (name, text, addresses) in [
      (
        'a sentence',
        'See https://example.com/a.',
        ['example.com/a.', 'example.com/a'],
      ),
      (
        'brackets',
        '(https://example.com/a)',
        ['example.com/a)', 'example.com/a'],
      ),
      (
        'brackets that belong to it',
        'https://example.com/a_(b)',
        ['example.com/a_(b)', 'example.com/a_(b'],
      ),
      (
        'Markdown',
        '[a](https://example.com/a) b',
        ['example.com/a)', 'example.com/a'],
      ),
      (
        'Markdown whose words are an address',
        '[https://example.com/a](https://example.com/b)',
        ['example.com/a', 'example.com/b)', 'example.com/b'],
      ),
      (
        'HTML',
        '<a href="https://example.com/?a=1&amp;b=2">x</a>',
        ['example.com/?a=1&amp;b=2', 'example.com/?a=1&b=2'],
      ),
      (
        'JSON',
        r'{"u":"https:\/\/example.com\/a?b=1\u0026c=2"}',
        ['example.com/a?b=1&c=2'],
      ),
      (
        'words without a scheme',
        'on example.com/docs or so',
        ['example.com/docs'],
      ),
      ('a mail address', 'write to me@example.com', ['example.com/']),
      (
        'a name of another script',
        'auf https://münchen.de/x und bücher.example',
        ['xn--mnchen-3ya.de/x', 'xn--bcher-kva.example/'],
      ),
      ('numbers and short names', '3.14, 1.2.3, e.g. and i.e.', <String>[]),
      ('nothing', 'a: b // c', <String>[]),
    ]) {
      test(name, () => expect(_found(text), addresses));
    }

    test('sites without a scheme only when wanted', () {
      expect(_found('example.com', onlyWithScheme: true), isEmpty);
    });

    test('text of any kind, quickly', () {
      final watch = Stopwatch()..start();
      for (final part in [
        'a.',
        '://',
        'http://',
        '.',
        'a://',
        'x@y.zz',
        '](',
      ]) {
        _found(part * (1000000 ~/ part.length));
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
    });
  });

  group('the name of a host', () {
    for (final (letters, ascii) in [
      ('münchen.de', 'xn--mnchen-3ya.de'),
      ('пример.испытание', 'xn--e1afmkfd.xn--80akhbyknj4f'),
      ('مثال.إختبار', 'xn--mgbh0fb.xn--kgbechtv'),
      ('例え.テスト', 'xn--r8jz45g.xn--zckzah'),
    ]) {
      test('$ascii goes both ways', () {
        expect(asciiHost(letters), ascii);
        expect(asciiHost(Uri.parse('https://$letters/').host), ascii);
        expect(readableHost(ascii), letters);
      });
    }

    test('stays as it is when it cannot be read', () {
      expect(asciiHost('example.com'), 'example.com');
      expect(readableHost('example.com'), isNull);
      expect(readableHost('xn--a-ä.de'), isNull);
      expect(readableHost('xn--99999999999.de'), isNull);
    });
  });
}
