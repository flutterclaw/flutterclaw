import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/markdown/address.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  group('words that name another place', () {
    for (final (text, address) in [
      ('google.com', 'https://evil.example/login'),
      ('https://google.com/login', 'https://google.com.evil.example'),
      ('www.bank.de', 'https://bank.de.example.org'),
      ('Sign in at paypal.com now', 'https://paypa1.com'),
      ('here', 'https://google.com@evil.example'),
      ('here', 'https://xn--ggle-55da.com'),
      ('here', 'https://g%D0%BE%D0%BEgle.com'),
      ('\u202Emoc.elgoog', 'https://evil.example'),
      ('help@bank.com', 'mailto:help@bank.example'),
      ('help@bank.com', 'https://bank.example'),
      ('+49 30 123456', 'tel:+900123456789'),
    ]) {
      test('$text, $address', () {
        expect(leadsElsewhere(text, Uri.parse(address)), isTrue);
      });
    }

    for (final (text, address) in [
      ('Read more', 'https://example.org/a'),
      ('example.org', 'https://www.example.org/a?b=c'),
      ('https://example.org/a', 'https://example.org/a'),
      ('docs.flutter.dev', 'https://flutter.dev/docs'),
      ('Node.js 22', 'https://nodejs.org'),
      ('README.md', 'https://github.com/a/b/README.md'),
      ('main.dart, line 3.5', 'https://github.com/a/b'),
      ('help@bank.com', 'mailto:help@bank.com'),
      ('030 123456', 'tel:+4930123456'),
      ('https://m%C3%BCller.de', 'https://m%C3%BCller.de'),
      ('mail to Ben', 'mailto:ben@example.org'),
    ]) {
      test('but not $text, $address', () {
        expect(leadsElsewhere(text, Uri.parse(address)), isFalse);
      });
    }
  });

  test('a site without a scheme is a site, a file is a file', () {
    expect('${addressOf('www.example.com/x')}', 'https://www.example.com/x');
    expect('${addressOf('flutter.dev')}', 'https://flutter.dev');
    expect('${addressOf('//evil.example/x')}', 'https://evil.example/x');
    expect(addressOf('notes/plan.md')!.hasScheme, isFalse);
    expect(addressOf('report.pdf')!.hasScheme, isFalse);
  });

  test('a label never brings back characters that hide or turn around', () {
    expect(
      linkLabel(Uri.parse('https://a.org/%E2%80%AEgpj.exe')),
      'a.org/%E2%80%AEgpj.exe',
    );
    expect(linkLabel(Uri.parse('https://a.org/caf%C3%A9/')), 'a.org/café');
    expect(linkLabel(Uri.parse('http://a.org/')), 'http://a.org');
  });

  testWidgets('an address with letters in an old encoding is shown', (
    tester,
  ) async {
    final address = Uri.parse('https://a.org/buscar?q=a%F1o');
    expect(linkLabel(address), 'a.org/buscar?q=a%F1o');
    await tester.pumpChat(
      Center(
        child: FcMarkdown(text: 'It is [here]($address).', onLink: (_) {}),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('It is here', findRichText: true), findsAny);
  });

  Future<List<Uri>> show(WidgetTester tester, String text) async {
    final opened = <Uri>[];
    await tester.pumpChat(
      Center(
        child: FcMarkdown(text: text, onLink: opened.add),
      ),
    );
    return opened;
  }

  testWidgets('shows where a link leads that names another place', (
    tester,
  ) async {
    final opened = await show(tester, '[google.com](https://evil.example/in)');
    Future<void> tap() async {
      await tester.tapAt(tester.getTopLeft(find.byType(FcMarkdown)) + _inText);
      await tester.pumpAndSettle();
    }

    await tap();
    expect(opened, isEmpty);
    expect(find.text('This link leads to evil.example'), findsOneWidget);
    expect(find.text('https://evil.example/in'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tap();
    await tester.tap(find.text('Open link'));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'evil.example');
  });

  testWidgets('opens an honest link at once', (tester) async {
    final opened = await show(tester, '[the docs](https://flutter.dev)');
    await tester.tapAt(tester.getTopLeft(find.byType(FcMarkdown)) + _inText);
    await tester.pumpAndSettle();
    expect(opened.single.host, 'flutter.dev');
  });

  testWidgets('a table begins where its language begins', (tester) async {
    await show(tester, '| الاسم | العمر |\n|---|---|\n| سارة | ٣٠ |');
    final name = tester.getCenter(
      find.textContaining('الاسم', findRichText: true),
    );
    final age = tester.getCenter(
      find.textContaining('العمر', findRichText: true),
    );
    expect(name.dx, greaterThan(age.dx));
  });

  testWidgets('a wide table scrolls by itself', (tester) async {
    final names = [for (var i = 0; i < 12; i++) 'Measurement$i'];
    await show(
      tester,
      '| ${names.join(' | ')} |\n|${'---|' * 12}\n| ${names.join(' | ')} |',
    );
    final last = find.textContaining('Measurement11', findRichText: true).first;
    expect(tester.getRect(last).left, greaterThan(400));
    await tester.drag(find.byType(FcTableView), const Offset(-3000, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(last).left, lessThan(400));
    expect(
      tester.getRect(find.byType(FcMarkdown)).left,
      greaterThanOrEqualTo(0),
    );
  });

  testWidgets('screen readers can copy the address', (tester) async {
    await show(tester, '[the docs](https://flutter.dev)');
    final node = tester.getSemantics(
      find.byWidgetPredicate(
        (one) =>
            one is Semantics &&
            (one.properties.customSemanticsActions?.isNotEmpty ?? false),
      ),
    );
    expect(
      node.getSemanticsData().customSemanticsActionIds?.map(
        (id) => CustomSemanticsAction.getAction(id)?.label,
      ),
      contains('Copy link: flutter.dev'),
    );
  });

  testWidgets('nothing in a text with links is without a name', (tester) async {
    for (final text in [
      '[The castle](https://a.example/b)',
      'See [the castle](https://a.example/b) today.',
      'See [the castle](https://a.example/b) and [the town](https://b.example/c).',
    ]) {
      await show(tester, text);
      expect(tester.findObstacles(target: 0), isEmpty, reason: text);
    }
  });
}

/// Inside of the first word.
const _inText = Offset(12, 10);
