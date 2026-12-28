import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAdaptiveTextSelectionToolbar, CupertinoTextField;
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, Material, TextField;

import 'composer_host.dart';
import 'support.dart';

void main() {
  late FcComposerController controller;
  setUp(() => controller = FcComposerController());
  tearDown(() => controller.dispose());

  final field = find.byType(EditableText);
  final toolbar = find.byWidgetPredicate(
    (widget) =>
        widget is AdaptiveTextSelectionToolbar ||
        widget is CupertinoAdaptiveTextSelectionToolbar,
  );

  /// The words in the menu that Flutter draws, in their order, also those that are
  /// not on its first page.
  List<String?> itemsOf(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: toolbar,
        matching: find.byType(Text, skipOffstage: false),
        skipOffstage: false,
      ),
    ))
      text.data,
  ];

  Widget composer(Copied copied, {bool takesFiles = true}) => ComposerHost(
    controller: controller,
    onPaste: takesFiles ? copied.takePicture : null,
    canPaste: takesFiles ? copied.look : null,
  );

  /// On the first word, if there is one. The menu is not on the screen yet.
  Future<void> longPress(WidgetTester tester) async {
    await tester.longPressAt(tester.getTopLeft(field) + const Offset(12, 12));
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) async {
    await longPress(tester);
    await tester.pumpAndSettle();
  }

  /// The page around an open menu changes all the time.
  Future<void> rebuild(WidgetTester tester, Widget child, FcLook look) =>
      tester.pumpFc(
        AgentTint(hue: AgentHue.coral, child: child),
        look: look,
      );

  for (final look in const [
    FcLook(DesignLanguage.material),
    FcLook(DesignLanguage.cupertino),
  ]) {
    group('drawn, ${look.name}', () {
      testWidgets('offers a picture in an empty field', (tester) async {
        final copied = Copied(tester, hasPicture: true);
        await tester.pumpChat(composer(copied), look: look);
        await open(tester);
        expect(itemsOf(tester), ['Paste']);
        expect(copied.reads, isEmpty);

        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        expect(copied.reads, ['picture']);
        expect(controller.text.text, isEmpty);
        expect(toolbar, findsNothing);
      });

      testWidgets('offers it once, where the text would be', (tester) async {
        controller.text.text = 'Hello';
        final copied = Copied(tester, text: 'A caption', hasPicture: true);
        await tester.pumpChat(composer(copied), look: look);
        await open(tester);
        final withText = itemsOf(tester);
        expect(withText.where((item) => item == 'Paste'), hasLength(1));

        copied.text = null;
        await tester.pumpChat(composer(copied), look: look);
        await open(tester);
        expect(itemsOf(tester), withText);
      });

      testWidgets('is the menu of the library for a text', (tester) async {
        for (final written in ['', 'Hello']) {
          final copied = Copied(tester, text: 'copied');
          Future<List<String?>> menuOf(Widget child) async {
            controller.text.text = written;
            await tester.pumpChat(child, look: look);
            await open(tester);
            return itemsOf(tester);
          }

          final usual = await menuOf(
            Center(
              child: look.language.isApple
                  ? CupertinoTextField(controller: controller.text)
                  : TextField(controller: controller.text),
            ),
          );
          expect(usual, contains('Paste'));
          expect(usual.contains('Define'), written.isNotEmpty);
          expect(await menuOf(composer(copied)), usual);
          expect(copied.reads, isEmpty);

          await tester.tap(find.text('Paste'));
          await tester.pumpAndSettle();
          expect(controller.text.text, 'copied');
          expect(toolbar, findsNothing);
        }
      });

      testWidgets('stays as it is without attachments', (tester) async {
        final copied = Copied(tester, hasPicture: true);
        await tester.pumpChat(composer(copied, takesFiles: false), look: look);
        await open(tester);
        expect(itemsOf(tester), isEmpty);

        copied.text = 'copied';
        await tester.pumpChat(composer(copied, takesFiles: false), look: look);
        await open(tester);
        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        expect(controller.text.text, 'copied');
        expect(copied.looks, 0);
        expect(copied.reads, ['text']);
      });

      testWidgets('looks when it opens, and shows itself when it knows', (
        tester,
      ) async {
        controller.text.text = 'Hello';
        final copied = Copied(tester, text: 'copied', hasPicture: true);
        await tester.pumpChat(composer(copied), look: look);
        await tester.showKeyboard(field);
        await tester.enterText(field, 'Hello again');
        await tester.pumpAndSettle();
        expect(copied.looks, 0);

        copied.delay = Completer();
        await longPress(tester);
        await tester.pump(const Duration(milliseconds: 200));
        expect(toolbar, findsNothing);
        copied.delay!.complete();
        await tester.pump();
        await tester.pump();
        final items = itemsOf(tester);
        expect(items, contains('Paste'));

        await rebuild(tester, composer(copied), look);
        expect(itemsOf(tester), items);
        expect(copied.looks, 1);
        expect(copied.reads, isEmpty);
      });

      testWidgets('does not wait for a phone that is busy', (tester) async {
        final copied = Copied(tester, hasPicture: true)..delay = Completer();
        controller.text.text = 'Hello';
        await tester.pumpChat(composer(copied), look: look);
        await longPress(tester);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        final items = itemsOf(tester);
        expect(items, contains('Copy'));
        expect(items, isNot(contains('Paste')));

        copied.delay!.complete();
        await tester.pumpAndSettle();
        expect(itemsOf(tester), items);
      });

      testWidgets('pastes what is there when it is pressed', (tester) async {
        final copied = Copied(tester, text: 'copied');
        await tester.pumpChat(composer(copied), look: look);
        await open(tester);
        copied
          ..text = null
          ..hasPicture = true;
        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        expect(copied.reads, ['picture']);

        await open(tester);
        copied
          ..text = 'copied'
          ..hasPicture = false;
        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        expect(controller.text.text, 'copied');
      });

      testWidgets('leaves no handle below a picture', (tester) async {
        final copied = Copied(tester, hasPicture: true);
        await tester.pumpChat(composer(copied), look: look);
        await open(tester);
        final overlay = tester
            .state<EditableTextState>(field)
            .selectionOverlay!;
        if (!look.language.isApple) expect(overlay.handlesAreVisible, isTrue);
        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        expect(overlay.handlesAreVisible, isFalse);
      });

      testWidgets('is a button for a screen reader', (tester) async {
        final copied = Copied(tester, hasPicture: true);
        await tester.pumpChat(composer(copied), look: look);
        await open(tester);
        expect(
          tester.getSemantics(find.text('Paste')),
          isSemantics(label: 'Paste', isButton: true, hasTapAction: true),
        );
      });
    });
  }

  group('of iOS 16 and later', () {
    const look = FcLook(DesignLanguage.cupertino);
    final onIos = TargetPlatformVariant.only(TargetPlatform.iOS);
    final systemMenu = find.byType(SystemContextMenu);

    Future<Copied> copy(
      WidgetTester tester, {
      String? text,
      bool hasPicture = false,
    }) async {
      tester.platformDispatcher.supportsShowingSystemContextMenu = true;
      addTearDown(
        tester.platformDispatcher.resetSupportsShowingSystemContextMenu,
      );
      return Copied(tester, text: text, hasPicture: hasPicture);
    }

    testWidgets('offers a picture in an empty field', variant: onIos, (
      tester,
    ) async {
      final copied = await copy(tester, hasPicture: true);
      await tester.pumpChat(composer(copied), look: look);
      await open(tester);
      expect(copied.menu, ['Paste']);
      expect(copied.reads, isEmpty);

      await copied.press('Paste');
      expect(copied.reads, ['picture']);
      expect(controller.text.text, isEmpty);
      expect(systemMenu, findsNothing);
    });

    testWidgets('offers it in place of the text', variant: onIos, (
      tester,
    ) async {
      controller.text.text = 'Hello';
      final copied = await copy(tester, text: 'A caption', hasPicture: true);
      await tester.pumpChat(composer(copied), look: look);
      await open(tester);
      final withCaption = copied.menu;
      expect(withCaption.take(3), ['cut', 'copy', 'Paste']);
      expect(withCaption, isNot(contains('paste')));

      await rebuild(tester, composer(copied), look);
      expect(copied.menus, hasLength(1));
      expect(copied.looks, 1);

      copied.text = null;
      await tester.pumpChat(composer(copied), look: look);
      await open(tester);
      expect(copied.menu, withCaption);
    });

    testWidgets('is that of the system for a text', variant: onIos, (
      tester,
    ) async {
      final copied = await copy(tester, text: 'copied');
      for (final written in ['', 'Hello']) {
        controller.text.text = written;
        await tester.pumpChat(
          Center(child: CupertinoTextField(controller: controller.text)),
          look: look,
        );
        await open(tester);
        final usual = copied.menus.last;
        expect(copied.menu, contains('paste'));
        for (final takesFiles in [true, false]) {
          await tester.pumpChat(
            composer(copied, takesFiles: takesFiles),
            look: look,
          );
          await open(tester);
          expect(copied.menus.last, usual);
        }
      }
      expect(copied.menus, hasLength(6));
      expect(copied.reads, isEmpty);
    });
  });

  for (final look in const [
    FcLook(DesignLanguage.material, textScale: 2, size: Size(320, 569)),
    FcLook(
      DesignLanguage.material,
      textScale: 2,
      size: Size(320, 569),
      direction: TextDirection.rtl,
    ),
  ]) {
    testWidgets('stays on a small screen, ${look.name}', (tester) async {
      controller.text.text = 'Hello';
      final copied = Copied(tester, hasPicture: true);
      await tester.pumpChat(composer(copied), look: look);
      await open(tester);
      final bar = tester.getRect(
        find.descendant(of: toolbar, matching: find.byType(Material)).first,
      );
      expect(bar.left, greaterThanOrEqualTo(8));
      expect(bar.right, lessThanOrEqualTo(312));
      expect(bar.top, greaterThanOrEqualTo(0));

      final paste = find.text('Paste');
      if (paste.hitTestable().evaluate().isEmpty) {
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
      }
      await tester.tap(paste);
      await tester.pumpAndSettle();
      expect(copied.reads, ['picture']);
    });
  }
}
