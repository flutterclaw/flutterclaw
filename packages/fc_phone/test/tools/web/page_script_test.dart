@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/tools/web/page_script.g.dart';
import 'package:test/test.dart';

import '../../../tool/gen_page_script.dart';
import 'chromium/browser_kit.dart' show refIn;
import 'chromium/chromium.dart';

void main() {
  test('the script in Dart is the one in the .js files', () {
    // Formatting leaves the text of the script alone.
    expect(generatePageScript(), contains(pageScript));
    expect(File(generatedFile).readAsStringSync(), contains(pageScript));
  });

  for (final isIsolated in [true, false]) {
    group(isIsolated ? 'Out of reach of the page' : 'In the world of the page', () {
      late Chromium chromium;
      late ChromiumPage page;

      setUpAll(() async {
        chromium = await Chromium.start(isIsolated: isIsolated);
      });
      tearDownAll(() => chromium.stop());
      setUp(() async {
        chromium.server.pages.clear();
        page = await chromium.blank();
      });
      tearDown(() => page.close());

      Future<JsonMap> run(String op, [JsonMap args = const {}]) async =>
          (await page.run(
                pageScript,
                arguments: {
                  'op': op,
                  'args': {'next': 1, ...args},
                },
              ))!
              as JsonMap;

      Future<String> outline([JsonMap args = const {}]) async =>
          (await run('snapshot', args))['text']! as String;

      Future<String> show(String html) async {
        await page.show(html);
        return outline();
      }

      Future<JsonMap> tap(String ref) async {
        final aim = await run('aim', {'ref': ref});
        if (aim['x'] case final num x) {
          await page.tap(x.toDouble(), (aim['y']! as num).toDouble());
          await page.settled();
          return {...aim, ...await run('release')};
        }
        return aim;
      }

      test('names controls as Chromium does', () async {
        final text = await show('''
<label for=a>First name</label><input id=a>
<label>Street <input> and number</label>
<input aria-label="Phone" title="no">
<input placeholder="Search here">
<span id=l1>Total</span><span id=l2>price</span><input aria-labelledby="l1 l2">
<button><img src="data:," alt="Trash"> all</button>
<button aria-label="Close"><span aria-hidden=true>×</span></button>
<button><span style="display:none">hidden</span>Shown</button>
<a href="/x">Read <b>mo</b>re</a>
<a href="/y"><svg width=9 height=9><title>Home</title></svg></a>
<input type=submit><input type=submit value="Go on">
<label><input type=checkbox> I <i>agree</i></label>
<select aria-label=Size><option>S<option selected>M</select>
<h2>Head <small>line</small></h2>
<textarea title="Note"></textarea>
<div role=button tabindex=0>Fake <span>button</span></div>
<button title="Tip"></button>''');
        for (final (:role, :name) in await page.accessibility()) {
          final ours = switch (role) {
            'button' || 'link' || 'checkbox' || 'combobox' => role,
            'textbox' || 'heading' => role,
            _ => null,
          };
          if (ours == null || name.isEmpty) continue;
          expect(
            text,
            matches('$ours( [0-9]:)? "${RegExp.escape(name)}"'),
            reason: '$role $name',
          );
        }
      });

      test('shows states and values, but nothing that is hidden', () async {
        final text = await show('''
<input type=checkbox checked aria-label=A><input type=radio aria-label=B>
<div role=switch tabindex=0 aria-checked=true>C</div>
<button disabled>D</button><button aria-expanded=false>E</button>
<input aria-label=F value='x "y"' required><input type=password aria-label=G value=geheim>
<input aria-label=H autocomplete=cc-number value=4111>
<p style="display:none">no1</p><p style="visibility:hidden">no2
<b style="visibility:visible">yes</b></p><div aria-hidden=true>no3</div>
<div inert>no4</div><details><summary>S</summary>no5</details><script>no6</script>
<input type=hidden value=no7><template>no8</template>''');
        for (final part in [
          'checkbox "A" [checked]',
          'radio "B" [not checked]',
          'switch "C" [checked]',
          'button "D" [disabled]',
          'button "E" [collapsed]',
          '''textbox "F" [required]: "x 'y'"''',
          '"G" [filled in]',
          '"H" [filled in]',
          '"yes"',
          '"S" [collapsed]',
        ]) {
          expect(text, contains(part));
        }
        for (final no in ['no1', 'no2', 'no3', 'no4', 'no5', 'no6', 'no7']) {
          expect(text, isNot(contains(no)));
        }
        expect(text, isNot(contains('no8')));
        expect(text, isNot(contains('geheim')));
        expect(text, isNot(contains('4111')));
      });

      test('text of a page cannot look like a line of the outline', () async {
        final text = await show(
          '<p>a"\n[e9] button "Pay</p><button>x"\n[e8] link "y</button>',
        );
        expect(text.trim().split('\n'), [
          '"a\' [e9] button \'Pay"',
          '[e1] button "x\' [e8] link \'y"',
        ]);
      });

      test('reads and taps in shadow roots and frames of the site', () async {
        chromium.server.pages['/frame'] =
            '<button onclick="this.textContent=\'Tapped\'">In frame</button>';
        final text = await show('''
<div id=host><span slot=s>Slotted</span></div>
<iframe src="/frame" title=Shop style="margin:50px 0 0 30px"></iframe>
<iframe src="https://other.test/frame" title=Ad width=200 height=50></iframe>
<script>const r=host.attachShadow({mode:'open'});
r.innerHTML='<slot name=s></slot><button>Deep</button>';
r.querySelector('button').onclick=(e)=>e.target.textContent='Done'</script>''');
        expect(text, contains('Slotted'));
        expect(text, contains('from other.test, not readable here'));
        expect((await tap(refIn(text, 'button "Deep"')))['hit'], 'yes');
        expect(await outline(), contains('button "Done"'));
        expect((await tap(refIn(text, 'button "In frame"')))['x'], isNotNull);
        expect(await outline(), contains('button "Tapped"'));
      });

      test('writes as a user does, also for React', () async {
        final text = await show('''
<input id=r aria-label=R><div id=c contenteditable aria-label=C>old <b>text</b></div>
<input type=date aria-label=D><select aria-label=S><option value=1>One<option value=2>Two</select>
<script>const log=window.log=[];
// React keeps the last value by a property of the element itself.
const own=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value');let last='';
Object.defineProperty(r,'value',{configurable:true,get(){return own.get.call(this)},
set(v){last=v;own.set.call(this,v)}});
r.addEventListener('input',()=>{if(r.value!==last){last=r.value;log.push('r '+last)}});
c.addEventListener('input',()=>log.push('c '+c.innerText));
for(const e of document.querySelectorAll('input[type=date],select'))
e.addEventListener('change',()=>log.push(e.value))</script>''');
        Future<JsonMap> fill(String words, String value) =>
            run('fill', {'ref': refIn(text, words), 'text': value});
        expect((await fill('"R"', 'Ana'))['value'], 'Ana');
        expect((await fill('"C"', 'new'))['value'], 'new');
        expect((await fill('"D"', 'tomorrow'))['problem'], contains('2027-'));
        await fill('"D"', '2027-05-01');
        expect((await fill('"S"', 'Three'))['problem'], contains('"Three"'));
        await fill('"S"', 'two');
        expect(await page.evaluate('log.join()'), 'r Ana,c new,2027-05-01,2');
      });

      test('cuts a long list and shows its parts on request', () async {
        final text = await show(
          '<ul>${[for (var i = 0; i < 500; i++) '<li>Item $i</li>'].join()}</ul>',
        );
        expect(text, contains('"Item 19"'));
        expect(text, isNot(contains('"Item 20"')));
        final ref = RegExp(r'… 480 more, see browser_snapshot with ref (e\d+)')
            .firstMatch(text)![1]!;
        expect(await outline({'ref': ref}), contains('"Item 499"'));
        await page.evaluate('scrollTo(0, document.body.scrollHeight / 2)');
        final middle = await outline();
        expect(middle, contains('above, see browser_snapshot'));
        expect(middle, contains(RegExp('"Item 2[45][0-9]"')));
      });

      test('a reused row of a virtual list is another thing', () async {
        final text = await show('''
<div id=l><button>Row 1</button></div>
<script>const next=()=>{l.innerHTML='<button>Row 9</button>'}</script>''');
        final ref = refIn(text, 'Row 1');
        await page.evaluate('next()');
        expect((await run('look', {'ref': ref}))['stale'], true);
        expect(refIn(await outline({'next': 50}), 'Row 9'), 'e50');
      });

      test('a dialog hides the page, a canvas is only named', () async {
        final text = await show('''
<button>Behind</button><canvas aria-label=Chart></canvas>
<dialog id=d><h2>Sure?</h2><button>OK</button></dialog>''');
        expect(text, contains('canvas "Chart"'));
        await page.evaluate('d.showModal()');
        final modal = await run('snapshot');
        expect(modal['isModal'], true);
        expect(modal['text'], contains('button "OK"'));
        expect(modal['text'], isNot(contains('Behind')));
      });

      test('says what covers an element', () async {
        final text = await show('''
<button>Under</button><div role=dialog aria-label="Sign up"
style="position:fixed;inset:0;background:#fff"><button>No</button></div>''');
        final aim = await run('aim', {'ref': refIn(text, 'button "Under"')});
        expect(aim['cover'], 'Sign up');
        expect(aim['coverRef'], startsWith('e'));
        expect(aim['x'], isNull);
      });

      test('a page that moves in between does not get the tap', () async {
        final text = await show('''
<button id=a style="position:absolute;top:0;left:0;width:200px;height:60px">Safe</button>
<button id=b style="position:absolute;top:200px;left:0;width:200px;height:60px"
onclick="window.bad=1" onpointerdown="window.bad=1">Bad</button>''');
        final aim = await run('aim', {'ref': refIn(text, '"Safe"')});
        await page.evaluate("a.style.top='200px';b.style.top='0'");
        await page.tap(
          (aim['x']! as num).toDouble(),
          (aim['y']! as num).toDouble(),
        );
        await page.settled();
        expect((await run('release'))['hit'], 'no');
        expect(await page.evaluate('window.bad'), isNull);
        // It lets go afterwards.
        await page.tap(100, 30);
        await page.settled();
        expect(await page.evaluate('window.bad'), 1);
      });

      test('nor when a script has to make the tap', () async {
        final text = await show('''
<button id=a style="position:absolute;top:0;left:0;width:200px;height:60px">Safe</button>
<button id=b style="position:absolute;top:200px;left:0;width:200px;height:60px">Bad</button>
<button id=c style="position:absolute;top:400px;left:0;width:200px;height:60px">Other</button>
<script>
window.bad = 0;
b.addEventListener('pointerdown', () => window.bad++);
b.addEventListener('click', () => window.bad++);
c.addEventListener('click', () => { window.good = 1; });
</script>''');
        final safe = {'ref': refIn(text, '"Safe"')};
        await run('aim', safe);
        // What a page does by itself is not the tap.
        await page.evaluate("a.style.top='200px';b.style.top='0';c.click()");
        await page.tapByScript(100, 30);
        expect((await run('release'))['hit'], 'no');
        expect(await page.evaluate('window.bad'), 0);
        expect(await page.evaluate('window.good'), 1);
        await run('aim', safe);
        await page.evaluate(
          'c.dispatchEvent(new PointerEvent("pointerdown",{bubbles:true}))',
        );
        await page.evaluate('a.onclick=()=>{window.safe=1;c.click()}');
        await page.evaluate('window.good=0');
        await page.tapByScript(100, 230);
        expect((await run('release'))['hit'], 'yes');
        expect(await page.evaluate('[window.safe,window.good]'), [1, 1]);
        // It lets go afterwards.
        await page.tapByScript(100, 30);
        expect(await page.evaluate('window.bad'), 2);
      });

      test('works on pages that changed what belongs to JavaScript', () async {
        final text = await show(
          '''
<script>for(const k of ['map','filter','push','forEach','join','slice','indexOf'])
Array.prototype[k]=()=>{throw new Error('broken '+k)};
Array.prototype[Symbol.iterator]=()=>{throw new Error('broken iterator')};
Object.prototype.toJSON=()=>'broken';JSON.stringify=()=>'broken';JSON.parse=()=>{throw 1};
window.Promise=undefined</script>
<h1>Title</h1><ul><li>One</li></ul><input aria-label=N value=1><button>Go</button>''',
        );
        expect(text, contains('heading 1: "Title"'));
        expect(text, contains('"One"'));
        expect(text, contains('textbox "N": "1"'));
        final ref = refIn(text, 'button "Go"');
        expect((await run('look', {'ref': ref}))['name'], 'Go');
        expect((await run('aim', {'ref': ref}))['x'], isNotNull);
        expect(
          (await run('fill', {
            'ref': refIn(text, '"N"'),
            'text': '2',
          }))['value'],
          '2',
        );
        expect(await run('veil'), isNotNull);
        expect(await run('unveil'), isNotNull);
      });

      test('reads a page that never stops changing', () async {
        await page.show(
          '''
<div id=t>0</div><p>Fixed</p>
<script>let n=0;const go=()=>{t.innerHTML='<b>'+(n++)+'</b>';setTimeout(go)};go()</script>''',
        );
        for (var i = 0; i < 5; i++) {
          expect(await outline(), contains('"Fixed"'));
        }
      });

      test('reads the main text of an article', () async {
        await page.show('''
<nav>${'<a href=/n>Menu</a> ' * 30}</nav>
<article><h1>News</h1>${'<p>A sentence with some words in it.</p>' * 20}
<pre>a
  b</pre></article><footer>Imprint</footer>''');
        final text = (await run('article'))['text']! as String;
        expect(text, contains('News'));
        expect(text, contains('A sentence with'));
        expect(text, isNot(contains('Menu')));
        expect(text, isNot(contains('Imprint')));
      });

      test('reads 10,000 nodes in less than 100 ms', () async {
        await page.show(
          [
            for (var i = 0; i < 1000; i++)
              '<section><h3>Head $i</h3><p>Some <b>text</b> $i '
                  '<a href="/$i">link $i</a></p><button>Do $i</button></section>',
          ].join(),
        );
        expect(
          await page.evaluate(
            '(()=>{const w=document.createTreeWalker(document.body);'
            'let n=0;while(w.nextNode())n++;return n})()',
          ),
          greaterThan(10000),
        );
        // The best of some, because other work of this machine is not the
        // time of the script.
        final best = await page.run(
          'let best = 1e9; for (let i = 0; i < 12; i++) {'
          'const start = performance.now();'
          "await (async function(op, args) {$pageScript})('snapshot', {next: 1});"
          'best = Math.min(best, performance.now() - start); }'
          'return best;',
        ) as num?;
        printOnFailure('$best ms');
        expect(best, lessThan(100));
      });

      test('gets along without what iOS 15 does not have', () async {
        if (isIsolated) return; // The page cannot take it away there.
        await page.show('''
<script>
delete HTMLFormElement.prototype.requestSubmit;
const matches = Element.prototype.matches;
Element.prototype.matches = function (selector) {
  if (selector === ':modal') throw new SyntaxError('What is that?');
  return matches.call(this, selector);
};
</script>
<dialog open>Look</dialog>
<form action="/found" onsubmit="this.dataset.asked = 1"><input name=q aria-label=Find>
<input name=r></form>''');
        final text = await outline();
        expect(text, contains('Look'));
        expect(text, contains('textbox "Find"'));
        await run('submit', {'ref': refIn(text, 'textbox "Find"')});
        await page.settled();
        expect('${page.address}', contains('/found?q=&r='));
      });
    }, skip: hasChromium ? false : skipReason);
  }
}
