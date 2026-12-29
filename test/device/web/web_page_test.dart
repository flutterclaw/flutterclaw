import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/shown_page.dart';
import 'package:flutterclaw/device/web/web_page.dart';
import 'package:flutterclaw/words/words.dart';

import '../../support/app_harness.dart';

void main() {
  late ValueNotifier<Uri?> address;
  late CancelToken end;
  NavigatorState? navigator;
  final home = Builder(
    builder: (context) {
      navigator = Navigator.of(context);
      return const SizedBox();
    },
  );

  setUp(() {
    address = ValueNotifier(Uri.parse('https://shop.example/basket'));
    end = CancelToken();
  });

  Future<bool> show({String askedBy = 'Kay', String reason = 'Pay, please'}) =>
      showWebPage(() => navigator)(
        ShownPage(
          address: address,
          askedBy: askedBy,
          reason: reason,
          view: () => const Placeholder(),
        ),
        end,
      );

  for (final look in AppLooks.all) {
    testWidgets('says who asks, why and where, ${look.name}', (tester) async {
      await TestApp().pump(tester, home: home, look: look);
      final answer = show();
      await tester.pumpAndSettle();
      expect(find.textContaining('shop.example'), findsOneWidget);
      expect(find.textContaining('Pay, please'), findsOneWidget);
      // The one who asks, and all others, for this is where a password is typed.
      expect(
        find.text(
          'Kay sees what you do here. All agents on this phone stay signed in '
          'where you sign in.',
        ),
        findsOneWidget,
      );
      expect(find.byType(Placeholder), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.shoot('web_page/${look.name}');
      navigator!.pop(true);
      expect(await answer, isTrue);
    });
  }

  for (final locale in Words.supportedLocales) {
    testWidgets('all of it can be read on a small phone, $locale', (
      tester,
    ) async {
      const small = FcLook(
        DesignLanguage.material,
        size: Size(320, 569),
        textScale: 2,
        padding: EdgeInsets.only(top: 24),
      );
      await TestApp().pump(tester, home: home, look: small, locale: locale);
      unawaited(show());
      await tester.pumpAndSettle();
      final shared = find.text(lookupWords(locale).webShared('Kay'));
      expect(shared, findsOneWidget);
      // The page itself keeps its place, and the text can be moved.
      expect(tester.getSize(find.byType(Placeholder)).height, greaterThan(200));
      final head = find.byType(SingleChildScrollView);
      await tester.drag(head, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(shared).dy,
        lessThanOrEqualTo(tester.getBottomLeft(head).dy),
      );
      expect(tester.takeException(), isNull);
      if (const {'de', 'ar'}.contains(locale.languageCode)) {
        await tester.shoot('web_page/small_${locale.languageCode}');
      }
      end.cancel();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('shows a site that is not secure and hidden letters', (
    tester,
  ) async {
    await TestApp().pump(tester, home: home);
    address.value = Uri.parse('http://bank.example:8080/');
    unawaited(show(reason: 'a\u202Eb'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not secure: bank.example:8080'), findsOne);
    expect(find.textContaining('\u202E'), findsNothing);
    address.value = Uri.parse('https://other.example/');
    await tester.pump();
    expect(find.text('other.example'), findsOne);
    end.cancel();
    await tester.pumpAndSettle();
  });

  testWidgets('goes away when the agent stops, even below another page', (
    tester,
  ) async {
    await TestApp().pump(tester, home: home);
    final answer = show();
    await tester.pumpAndSettle();
    unawaited(
      navigator!.push(
        PageRouteBuilder<void>(pageBuilder: (_, _, _) => const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    end.cancel();
    expect(await answer, isFalse);
    await tester.pumpAndSettle();
    expect(find.byType(WebPage, skipOffstage: false), findsNothing);
    expect(await show(), isFalse);
  });

  testWidgets('without a window there is nobody to ask', (tester) async {
    navigator = null;
    expect(await show(), isFalse);
  });

  test('a long host keeps the end, which says whose it is', () {
    final site = siteOf(
      Uri.parse('https://${'bank.example.' * 9}evil.example'),
    );
    expect(site, startsWith('…'));
    expect(site, endsWith('evil.example'));
    expect(siteOf(Uri.parse('about:blank')), 'about');
  });
}
