import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _photo = FakeFile(
  id: 'photo',
  name: 'Tram 28.jpg',
  mimeType: 'image/jpeg',
  size: 840000,
);

/// What the composer offers to do with a file that waits in it.
final _waiting = find.bySemanticsLabel(RegExp(r'^Remove, Tram 28\.jpg'));

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  Future<void> openMenu(WidgetTester tester) async {
    await tester.longPress(field());
    await tester.pumpAndSettle();
  }

  testWidgets('a copied picture is attached from the menu', (tester) async {
    final copied = Copied(tester);
    app.outside.onClipboard = const [_photo];
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    expect(app.outside.calls, isEmpty);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(_waiting, findsOneWidget);
    expect(find.text('Paste'), findsNothing);
    expect(app.outside.calls, ['paste files']);
    expect(copied.reads, isEmpty);
  });

  testWidgets(
    'a picture for a model that sees none is told before it is sent',
    (tester) async {
      Copied(tester);
      app.outside.onClipboard = const [_photo];
      // The list of models has not come yet, as in an app that just opened.
      app.machine.models
        ..menu.value = const ModelMenu()
        ..next = const ModelMenu(
          defaultId: 'anthropic/claude-sonnet-5-6',
          options: [
            ModelOption(
              id: 'anthropic/claude-sonnet-5-6',
              name: 'Blind',
              provider: 'anthropic',
              seesImages: false,
            ),
          ],
        );
      await app.pump(tester, at: chatAt(newChat()));
      final warning = find.textContaining('Blind can’t see pictures');
      expect(warning, findsNothing);
      await openMenu(tester);
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(warning, findsOneWidget);
    },
  );

  testWidgets('the models cannot be read while the machine is away', (
    tester,
  ) async {
    app
      ..outside.onClipboard = const [_photo]
      ..machine.models.trouble = const Trouble(TroubleKind.unreachable);
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(find.textContaining('can’t see pictures'), findsNothing);
    // Nothing went wrong that belongs in the log.
    expect(tester.takeException(), isNull);
  });

  testWidgets('a copied text is written as before', (tester) async {
    Copied(tester, text: 'See you at nine');
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(tester.written, 'See you at nine');
  });

  testWidgets('who says no to the system is told, and not asked again', (
    tester,
  ) async {
    final copied = Copied(tester, text: 'A caption');
    app.outside
      ..onClipboard = const [_photo]
      ..nextTrouble = const Trouble(TroubleKind.notFound);
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This can’t be pasted.'), findsOneWidget);
    expect(_waiting, findsNothing);
    expect(tester.written, isEmpty);
    expect(copied.reads, isEmpty);
  });

  testWidgets('a text is pasted whatever goes wrong with files', (
    tester,
  ) async {
    Copied(tester, text: 'See you at nine');
    app.outside.nextTrouble = const Trouble(TroubleKind.broken);
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(tester.written, 'See you at nine');
    expect(find.text('Something went wrong.'), findsNothing);
  });

  testWidgets('what is too large is said, also when it looks like a text', (
    tester,
  ) async {
    final copied = Copied(tester, text: 'The address of a document');
    app.outside.nextTrouble = const Trouble(TroubleKind.tooLarge);
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(find.text('This is too large.'), findsOneWidget);
    expect(tester.written, isEmpty);
    expect(copied.reads, isEmpty);
  });

  testWidgets('who leaves while a file is read is not disturbed', (
    tester,
  ) async {
    for (final trouble in [null, const Trouble(TroubleKind.notFound)]) {
      app = TestApp()..fillWithSamples();
      final copied = Copied(tester, text: 'A caption');
      final reading = Completer<void>();
      app.outside
        ..onClipboard = const [_photo]
        ..nextTrouble = trouble
        ..delay = reading.future;
      final chat = app.chatNamed('Trip to Lisbon').ref;
      await tester.pumpWidget(const SizedBox.shrink());
      await app.pump(tester, at: chatAt(chat));
      await openMenu(tester);
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      reading.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('can’t be pasted'), findsNothing);
      expect(copied.reads, isEmpty);
    }
  });

  testWidgets('a machine without attachments gets no picture', (tester) async {
    Copied(tester);
    app
      ..outside.onClipboard = const [_photo]
      ..machine.info.value = app.machine.info.value.copyWith(
        abilities: const {},
      );
    await app.pump(tester, at: chatAt(newChat()));
    await openMenu(tester);
    expect(find.text('Paste'), findsNothing);
  });

  testWidgets(
    'the menu of an iPhone says it in the words of iOS',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.platformDispatcher.supportsShowingSystemContextMenu = true;
      addTearDown(
        tester.platformDispatcher.resetSupportsShowingSystemContextMenu,
      );
      final copied = Copied(tester);
      for (final (language, word) in [
        ('es', 'Pegar'),
        ('ja', 'ペースト'),
        ('hi', 'पेस्ट करें'),
        ('nl', 'Plak'),
      ]) {
        app = TestApp(isAndroid: false)..fillWithSamples();
        app.outside.onClipboard = const [_photo];
        await tester.pumpWidget(const SizedBox.shrink());
        await app.pump(
          tester,
          at: chatAt(newChat()),
          look: AppLooks.cupertino,
          locale: Locale(language),
        );
        await openMenu(tester);
        expect(copied.menu, [word]);
        await copied.press(word);
        expect(app.outside.calls, ['paste files']);
      }
    },
  );
}
