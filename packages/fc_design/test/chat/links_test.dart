import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/markdown/address.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// A site with one answer for everything.
final class _Site extends Fake implements HttpClient {
  _Site({required this.isThere});

  final bool isThere;
  final asked = <Uri>[];

  @override
  bool autoUncompress = false;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    asked.add(url);
    return _Request(isThere: isThere);
  }
}

final class _Request extends Fake implements HttpClientRequest {
  _Request({required this.isThere});

  final bool isThere;

  @override
  Future<HttpClientResponse> close() async => _Response(isThere: isThere);
}

final class _Response extends Fake implements HttpClientResponse {
  _Response({required this.isThere});

  static const _pixel =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
      'hgGAWjR9awAAAABJRU5ErkJggg==';

  final bool isThere;

  @override
  int get statusCode => isThere ? HttpStatus.ok : HttpStatus.notFound;

  @override
  int get contentLength => base64.decode(_pixel).length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(base64.decode(_pixel)).listen(onData, onDone: onDone);

  @override
  Future<E> drain<E>([E? futureValue]) async => futureValue as E;
}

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

  group('a picture from the internet', () {
    const text = 'Look:\n\n![A cat](https://pictures.example/cat.png?me=1)';

    setUp(imageCache.clear);

    Future<_Site> at(WidgetTester tester, {required bool isThere}) async {
      final site = _Site(isThere: isThere);
      debugNetworkImageHttpClientProvider = () => site;
      await show(tester, text);
      return site;
    }

    Future<void> load(WidgetTester tester) async {
      await tester.tap(find.text('Load'));
      // The answer comes in the time of the test, and the decoder has its own.
      for (var i = 0; i < 100 && find.text('Load').evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pumpAndSettle();
      debugNetworkImageHttpClientProvider = null;
    }

    testWidgets('is loaded with a tap and not before', (tester) async {
      final site = await at(tester, isThere: true);
      expect(find.text('A cat'), findsOneWidget);
      expect(find.text('pictures.example'), findsOneWidget);
      expect(site.asked, isEmpty);
      await load(tester);
      expect(site.asked, hasLength(1));
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Load'), findsNothing);
      expect(find.bySemanticsLabel('A cat'), findsOneWidget);
    });

    testWidgets('that is not there says so', (tester) async {
      await at(tester, isThere: false);
      await load(tester);
      expect(tester.takeException(), isNull);
      expect(find.text("This image can't be shown"), findsOneWidget);
      expect(find.bySemanticsLabel('Open link'), findsOneWidget);
    });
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
}

/// Inside of the first word.
const _inText = Offset(12, 10);
