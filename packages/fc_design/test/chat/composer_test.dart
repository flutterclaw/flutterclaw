import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/composer/pill.dart';
import 'package:fc_design/src/chat/composer/role.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'composer_host.dart';
import 'support.dart';

const _looks = [
  FcLook(DesignLanguage.cupertino),
  FcLook(DesignLanguage.material),
];

void main() {
  late FcComposerController controller;
  setUp(() => controller = FcComposerController());
  tearDown(() => controller.dispose());

  ComposerHostState host(WidgetTester tester) =>
      tester.state(find.byType(ComposerHost));
  Finder button(String label) => find.bySemanticsLabel(label);
  final field = find.byType(EditableText);

  test('one place means one thing at a time', () {
    (ComposerRole, bool) role(String when, {bool ready = true}) => composerRole(
      hasDraft: when.contains('d'),
      canSend: ready,
      working: when.contains('w'),
      canStop: when.contains('s'),
      canTalk: when.contains('t'),
      guarded: when.contains('g'),
    );
    expect(role('t'), (ComposerRole.talk, true));
    expect(role(''), (ComposerRole.send, false));
    expect(role('dt'), (ComposerRole.send, true));
    expect(role('dt', ready: false), (ComposerRole.send, false));
    expect(role('wst'), (ComposerRole.stop, true));
    expect(role('wt'), (ComposerRole.stop, false));
    expect(role('wsdt'), (ComposerRole.send, true));
    expect(role('wsg'), (ComposerRole.stop, false));
    expect(role('dg'), (ComposerRole.send, false));
  });

  for (final look in _looks) {
    testWidgets('no frame of a new symbol fails, ${look.name}', (tester) async {
      await tester.pumpChat(
        ComposerHost(controller: controller),
        look: FcLook(look.language, reduceMotion: false),
        settle: false,
      );
      await tester.enterText(field, 'Hello');
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        expect(tester.takeException(), isNull);
      }
    });

    group(look.name, () {
      testWidgets('talks, sends and stops, but not with a double tap', (
        tester,
      ) async {
        await tester.pumpChat(ComposerHost(controller: controller), look: look);
        await tester.tap(button('Talk'));
        expect(host(tester).talks, 1);

        await tester.enterText(field, 'Hello');
        await tester.pumpAndSettle();
        expect(button('Talk'), findsNothing);
        await tester.tap(button('Send'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(host(tester).sent, [('Hello', FcSendMode.now)]);
        expect(controller.draft, const FcDraft());

        await tester.tap(button('Stop'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(host(tester).stops, 0);

        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(button('Stop'));
        await tester.pumpAndSettle();
        expect(host(tester).stops, 1);
        expect(tester.binding.hasScheduledFrame, isFalse);
      });

      testWidgets('Escape stops the agent, whatever is written', (
        tester,
      ) async {
        await tester.pumpChat(
          ComposerHost(controller: controller, working: true),
          look: look,
        );
        await tester.enterText(field, 'Also buy milk');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(host(tester).stops, 1);
        expect(controller.text.text, 'Also buy milk');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(host(tester).stops, 1);
      });

      testWidgets('large words cut the model and never the effort', (
        tester,
      ) async {
        await tester.pumpChat(
          Center(
            child: SizedBox(
              width: 140,
              child: ComposerPill(
                FcComposerPill(
                  label: 'A model with a very long name',
                  detail: 'Medium',
                  onTap: () {},
                ),
              ),
            ),
          ),
          look: FcLook(look.language, textScale: 2),
        );
        expect(tester.takeException(), isNull);
        final effort = tester.renderObject<RenderParagraph>(
          find.text('Medium', findRichText: true).last,
        );
        expect(effort.didExceedMaxLines, isFalse);
        expect(
          button('A model with a very long name · Medium'),
          findsOneWidget,
        );
      });

      testWidgets('a pill without room leaves out the company, and nothing '
          'that tells models apart', (tester) async {
        Future<String> shown(String label, double width) async {
          await tester.pumpChat(
            Center(
              child: SizedBox(
                width: width,
                child: ComposerPill(FcComposerPill(label: label, onTap: () {})),
              ),
            ),
            look: look,
          );
          return tester
              .renderObject<RenderParagraph>(find.byType(RichText).first)
              .text
              .toPlainText();
        }

        expect(await shown('Claude Sonnet 5.6', 300), 'Claude Sonnet 5.6');
        expect(await shown('Claude Sonnet 5.6', 120), 'Sonnet 5.6');
        expect(await shown('Gemini 3 Pro', 90), 'Gemini 3 Pro');
        expect(await shown('Sonnet · High', 90), 'Sonnet · High');
      });

      testWidgets('large words of a pill shrink before they are cut', (
        tester,
      ) async {
        await tester.pumpChat(
          Center(
            child: SizedBox(
              width: 130,
              child: ComposerPill(
                FcComposerPill(
                  label: 'Claude Sonnet 5.6',
                  detail: 'Medium',
                  onTap: () {},
                ),
              ),
            ),
          ),
          look: FcLook(look.language, textScale: 2),
        );
        final name = tester.renderObject<RenderParagraph>(
          find.text('Sonnet 5.6', findRichText: true).last,
        );
        expect(name.didExceedMaxLines, isFalse);
        // And both lines alike.
        expect(
          tester
              .getRect(find.text('Sonnet 5.6', findRichText: true).last)
              .height,
          tester.getRect(find.text('Medium', findRichText: true).last).height,
        );
      });

      testWidgets('steers with a tap and queues with a long press', (
        tester,
      ) async {
        await tester.pumpChat(
          ComposerHost(controller: controller, working: true),
          look: look,
        );
        await tester.enterText(field, 'Also buy milk');
        await tester.pumpAndSettle();
        await tester.longPress(button('Send'));
        await tester.pumpAndSettle();
        expect(find.text('Steer now'), findsOneWidget);
        await tester.tap(find.text('Send after this'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(host(tester).sent, [('Also buy milk', FcSendMode.queue)]);

        await tester.enterText(field, 'And bread');
        await tester.pumpAndSettle();
        await tester.tap(button('Send'));
        await tester.pump(const Duration(seconds: 1));
        expect(host(tester).sent.last, ('And bread', FcSendMode.steer));
      });

      testWidgets('grows to six lines and keeps its text field', (
        tester,
      ) async {
        await tester.pumpChat(ComposerHost(controller: controller), look: look);
        final state = tester.state(field);
        final low = tester.getSize(find.byType(FcGlassSurface)).height;
        expect(low, look.language == DesignLanguage.material ? 60 : 56);
        await tester.enterText(field, 'a\n' * 5);
        await tester.pumpAndSettle();
        final high = tester.getSize(field).height;
        await tester.enterText(field, 'a\n' * 30);
        await tester.pumpAndSettle();
        expect(tester.getSize(field).height, high);
        expect(tester.state(field), same(state));
      });
    });
  }

  for (final look in _looks) {
    testWidgets('the Tab key goes through all of it, ${look.name}', (
      tester,
    ) async {
      await tester.pumpFcApp(
        home: FcPage(
          title: 'Chat',
          child: ComposerHost(
            controller: controller,
            add: [FcAction(label: 'Photos', onSelected: () {})],
          ),
        ),
        look: look,
      );
      // From the text over the buttons below it, and out at the end.
      final passed = <Rect>[];
      for (var step = 0; step < 5; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        passed.add(FocusManager.instance.primaryFocus!.rect);
      }
      expect(controller.focusNode.hasFocus, isFalse);
      for (final (index, part) in [
        field,
        button('Add'),
        find.byType(ComposerPill),
        button('Dictate'),
        button('Talk'),
      ].indexed) {
        expect(
          passed[index].overlaps(tester.getRect(part).deflate(8)),
          isTrue,
          reason: '$index',
        );
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      for (var step = 0; step < 4; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      expect(controller.focusNode.hasFocus, isTrue);
    });
  }

  testWidgets('Enter sends, Shift with Enter does not, Control waits', (
    tester,
  ) async {
    await tester.pumpChat(ComposerHost(controller: controller, working: true));
    await tester.enterText(field, 'One');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    expect(host(tester).sent, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(host(tester).sent, [('One', FcSendMode.steer)]);

    await tester.enterText(field, 'Two');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump(const Duration(seconds: 1));
    expect(host(tester).sent.last, ('Two', FcSendMode.queue));
  });

  testWidgets('what cannot reach the agent now is queued', (tester) async {
    controller.draft = const FcDraft(text: 'Later');
    await tester.pumpChat(
      ComposerHost(controller: controller, working: true, canSteer: false),
    );
    await tester.tap(button('Send'));
    await tester.pump(const Duration(seconds: 1));
    expect(host(tester).sent, [('Later', FcSendMode.queue)]);
  });

  testWidgets('Enter can begin a line, and Control sends then', (tester) async {
    final sent = <String>[];
    await tester.pumpChat(
      FcComposer(
        controller: controller,
        hint: 'Ask',
        enterSends: false,
        onSend: (draft, _) => sent.add(draft.text),
      ),
    );
    await tester.enterText(field, 'One');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump(const Duration(seconds: 1));
    expect(sent.single.trim(), 'One');
  });

  testWidgets('offers one way to send where nothing can wait', (tester) async {
    controller.draft = const FcDraft(text: 'Now');
    await tester.pumpChat(
      FcComposer(
        controller: controller,
        hint: 'Ask',
        working: true,
        canQueue: false,
        onSend: (_, _) {},
      ),
    );
    await tester.longPress(button('Send'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Send after this'), findsNothing);
  });

  testWidgets('Enter ends the word of an input method first', (tester) async {
    await tester.pumpChat(ComposerHost(controller: controller));
    await tester.showKeyboard(field);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'にほん',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(host(tester).sent, isEmpty);
  });

  testWidgets('a long paste becomes a file and leaves the text alone', (
    tester,
  ) async {
    await tester.pumpChat(
      ComposerHost(
        controller: controller,
        onLongPaste: (text) => FcAttachment(
          id: 'paste',
          name: 'Pasted text',
          kind: FcAttachmentKind.text,
          detail: '${text.length} characters',
        ),
      ),
    );
    await tester.enterText(field, 'Sum this up: ');
    final log = 'line\n' * 100;
    await tester.enterText(field, 'Sum this up: $log');
    await tester.pumpAndSettle();
    expect(controller.text.text, 'Sum this up: ');
    expect(find.text('500 characters'), findsOneWidget);

    await tester.tap(button('Remove, Pasted text'));
    await tester.pumpAndSettle();
    expect(controller.attachments, isEmpty);
  });

  testWidgets('pastes text only if the app takes nothing else', (tester) async {
    var hasPicture = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' => {'text': 'from the clipboard'},
        'Clipboard.hasStrings' => {'value': true},
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpChat(
      ComposerHost(controller: controller, onPaste: () async => hasPicture),
    );
    await tester.showKeyboard(field);
    Future<void> paste() async {
      Actions.invoke(
        tester.element(
          find.descendant(of: field, matching: find.byType(Scrollable)).first,
        ),
        const PasteTextIntent(SelectionChangedCause.keyboard),
      );
      await tester.pumpAndSettle();
    }

    await paste();
    expect(controller.text.text, isEmpty);
    hasPicture = false;
    await paste();
    expect(controller.text.text, 'from the clipboard');
  });

  testWidgets('with large text it covers no more than a line of the page', (
    tester,
  ) async {
    const look = FcLook(DesignLanguage.cupertino, textScale: 2);
    await tester.pumpChat(ComposerHost(controller: controller), look: look);
    double height() => tester.getSize(find.byType(FcGlassSurface)).height;
    expect(height(), lessThan(80));
    final hint = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text('Ask Molty anything'),
        matching: find.byType(RichText),
      ),
    );
    expect(hint.didExceedMaxLines, isFalse);

    // The tools come with the keyboard.
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(height(), greaterThan(80));
    expect(tester.takeException(), isNull);
  });
}
