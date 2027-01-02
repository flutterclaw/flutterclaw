@Timeout(Duration(minutes: 2))
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/web/page_script.g.dart';
import 'package:test/test.dart';

import 'chromium/chromium.dart';

/// The addresses of links in the text of a page.
void main() =>
    group('In Chromium', _tests, skip: hasChromium ? false : skipReason);

void _tests() {
  late Chromium chromium;
  late ChromiumPage page;
  late String site;

  setUpAll(() async => chromium = await Chromium.start());
  tearDownAll(() => chromium.stop());
  setUp(() async {
    chromium.server.pages.clear();
    page = await chromium.blank();
  });
  tearDown(() => page.close());

  Future<JsonMap> read([JsonMap args = const {}]) async {
    final answer =
        (await page.run(
              pageScript,
              arguments: {
                'op': 'article',
                'args': {'next': 1, ...args},
              },
            ))!
            as JsonMap;
    final address = Uri.parse(answer.str('address')!);
    site = address.replace(path: '', query: null).removeFragment().toString();
    site = '${address.scheme}://${address.authority}';
    return answer;
  }

  Future<String> textOf(String html) async {
    await page.show(html);
    return (await read()).str('text')!;
  }

  test('says where links lead', () async {
    final text = await textOf('''
<p>See <a href="/p/kettle-1?x=1"> the <b>kettle</b> </a>, <a href="https://other.test/a_(b)">a pot</a>.</p>
<h3><a href="two">Kettle two</a></h3>
<p><a href="https://plain.test/x">https://plain.test/x</a></p>''');
    expect(text, contains('See [the kettle]($site/p/kettle-1?x=1)'));
    expect(text, contains('[a pot](https://other.test/a_%28b%29).'));
    expect(text, contains('### [Kettle two]($site/two)'));
    expect(text, isNot(contains('[https')));
  });

  test('follows the base of the page, and knows pages behind a #', () async {
    final text = await textOf('''
<base href="https://base.test/shop/"><p><a href="p/1">One</a></p>''');
    expect(text, '[One](https://base.test/shop/p/1)');
    final inside = await textOf('<p><a href="#/item/3">Three</a></p>');
    expect(inside, '[Three]($site/#/item/3)');
  });

  test('leaves out addresses that lead nowhere or are of no use', () async {
    final text = await textOf('''
<h2>Head <a href="#head">mark</a></h2>
<p><a href="javascript:go()">Go</a> <a href="mailto:a@b.test">Write</a>
<a href="http://[no">Broken</a> <a>None</a>
<a href="/?q=${'x' * 300}">Long</a> <a href="/empty"><i></i></a></p>''');
    expect(text, '## Head mark\n\nGo Write Broken None Long');
  });

  test('writes the address of a card once, at its end', () async {
    final text = await textOf(
      '''
<a href="/p/1"><img alt="A kettle" src="data:,"><h3>Kettle one</h3><div>1.99 EUR</div></a>
<div><a href="/p/2"><img alt="Blue" src="data:,"></a><h3><a href="/p/2">Kettle two</a></h3></div>''',
    );
    expect(
      text,
      '[picture: A kettle]\n\n### Kettle one\n\n1.99 EUR <$site/p/1>\n'
      '[[picture: Blue]]($site/p/2)\n\n### Kettle two',
    );
  });

  test('reads the links of tables and of lists of files', () async {
    final text = await textOf('''
<table><tr><th>Office</th><th>Map</th></tr>
<tr><td><a href="/o/1"><div>Town</div><div>hall</div></a><button>Save</button></td><td>No<br>map</td></tr>
<tr><td>Pool <span style="display:none">secret</span><a href="/o/2">open</a>
<select><option>Many</select></td></tr></table>
<pre><a href="a.txt">a.txt</a>  12 KB
<a href="f()">f()</a></pre>
<pre><code><a href="/type">String</a> name</code></pre>''');
    expect(
      text,
      contains('Office | Map\n[Town hall]($site/o/1) Save | No map'),
    );
    expect(text, contains('\nPool [open]($site/o/2)\n'));
    expect(
      text,
      contains(
        '```\na.txt  12 KB\nf()\n```\n\n'
        '[a.txt]($site/a.txt)\n[f()]($site/f%28%29)\n',
      ),
    );
    expect(text, contains('```\nString name\n```'));
    expect(text, isNot(contains('/type')));
  });

  test('takes the same part of a page as before', () async {
    final text = await textOf('''
<nav>${'<a href=/n>Menu</a> ' * 30}</nav>
<article>${'<p>A sentence with some words in it.</p>' * 20}<p><a href="/more">More</a></p></article>
<footer><a href="/i">Imprint</a></footer>''');
    expect(text, startsWith('A sentence with'));
    expect(text, endsWith('[More]($site/more)'));
  });

  test('reads a long list quickly', () async {
    await page.show(
      [
        for (var i = 0; i < 3000; i++)
          '<div><a href="/p/$i"><h3>Kettle $i</h3></a><p>Price $i</p></div>',
      ].join(),
    );
    final watch = Stopwatch()..start();
    final text = (await read()).str('text')!;
    expect('<$site/p/'.allMatches(text), hasLength(3000));
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });
}
