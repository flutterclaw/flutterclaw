import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  Widget page(Widget child) => SingleChildScrollView(child: child);

  testWidgets('the question is read before the buttons that answer it', (
    tester,
  ) async {
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: 'Plan the trip',
          state: FcSendState.failed,
          problem: 'This costs 4 dollars. Send it?',
          onRetry: () {},
          retryLabel: 'Send anyway',
          onDiscard: () {},
        ),
      ),
    );
    final read = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .toList();
    expect(
      read.indexWhere((label) => label.contains('4 dollars')),
      lessThan(read.indexWhere((label) => label.contains('Send anyway'))),
    );
    expect(
      tester.getBottomLeft(find.textContaining('4 dollars')).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Send anyway')).dy),
    );
  });

  for (final (look, target) in [
    (const FcLook(DesignLanguage.material), 48.0),
    (const FcLook(DesignLanguage.material, direction: TextDirection.rtl), 48.0),
    (const FcLook(DesignLanguage.glass), 44.0),
  ]) {
    testWidgets('screen readers have a button for the actions of a message, '
        '${look.name}', (tester) async {
      final handle = tester.ensureSemantics();
      // In a transcript, whose margin the button reaches into.
      Future<void> show({required bool byReader}) => tester.pumpChat(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(accessibleNavigation: byReader),
            child: FcTranscript(
              ids: const ['a'],
              itemBuilder: (context, id) =>
                  const FcUserBubble(text: 'Plan the trip', time: '9:41'),
            ),
          ),
        ),
        look: look,
      );
      await show(byReader: false);
      expect(find.bySemanticsLabel('Message actions'), findsNothing);
      await show(byReader: true);
      final button = find.bySemanticsLabel('Message actions');
      final size = tester.getSemantics(button).rect.size;
      expect(size.width, greaterThanOrEqualTo(target));
      expect(size.height, greaterThanOrEqualTo(target));
      // A finger at the edge of it counts as well.
      final drawn = tester.getRect(find.byType(FcIconButton));
      final isLeft = look.direction == TextDirection.rtl;
      await tester.tapAt(
        isLeft
            ? drawn.centerLeft + const Offset(4, 0)
            : drawn.centerRight - const Offset(4, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Select text'), findsOneWidget);
      handle.dispose();
    });
  }

  testWidgets('the keyboard reaches a message and what can be done with it', (
    tester,
  ) async {
    await tester.pumpChat(
      page(const FcUserBubble(text: 'Plan the trip', time: '9:41')),
    );
    // The app has the Tab key, this stage does not.
    primaryFocus!.nextFocus();
    await tester.pumpAndSettle();
    expect(find.text('9:41'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('9:41'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('9:41'), findsNothing);
  });

  for (final message in const [
    FcUserBubble(text: 'Then Sintra.'),
    FcReply(text: 'Then Sintra.', agent: 'Molty'),
  ]) {
    testWidgets('a ${message.runtimeType} may go while its menu is open', (
      tester,
    ) async {
      final isThere = ValueNotifier(true);
      addTearDown(isThere.dispose);
      await tester.pumpChat(
        page(
          ValueListenableBuilder(
            valueListenable: isThere,
            builder: (context, isThere, _) =>
                isThere ? message : const SizedBox(),
          ),
        ),
      );
      await tester.longPress(
        find.textContaining('Sintra', findRichText: true).first,
      );
      await tester.pumpAndSettle();
      isThere.value = false;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select text'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final language in [DesignLanguage.glass, DesignLanguage.material]) {
    testWidgets('"Select text" begins with all of the message, '
        '${language.name}', (tester) async {
      final copied = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text']);
          }
          return null;
        },
      );
      await tester.pumpChat(
        page(const FcReply(text: 'Two days.\n\nThen Sintra.', agent: 'Molty')),
        look: FcLook(language),
      );
      await tester.longPress(find.textContaining('Sintra', findRichText: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select text'));
      await tester.pumpAndSettle();
      Actions.invoke(
        tester.element(find.byType(FcMarkdown)),
        CopySelectionTextIntent.copy,
      );
      await tester.pumpAndSettle();
      expect(copied, ['Two days.\n\nThen Sintra.']);
    });
  }

  testWidgets('a message of files has its time and its menu', (tester) async {
    await tester.pumpChat(
      page(
        FcUserBubble(
          text: '',
          time: '9:41',
          attachments: [
            const PaintedImage(AgentHue.wing).attachment('beach.jpg'),
          ],
          actions: [FcAction(label: 'New chat from here', onSelected: () {})],
        ),
      ),
    );
    await tester.longPress(find.byType(FcAttachmentGrid));
    await tester.pumpAndSettle();
    expect(find.text('New chat from here'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
  });

  group('the buttons below a message', () {
    Widget chat({double gap = FcSpace.x6}) => FcTranscript(
      ids: const ['a', 'b'],
      gap: (_, _) => gap,
      itemBuilder: (context, id) => id == 'a'
          ? const FcReply(text: 'An answer', agent: 'Molty', showActions: true)
          : const FcUserBubble(text: 'Thanks', time: '9:41'),
    );

    for (final language in [DesignLanguage.glass, DesignLanguage.material]) {
      for (final direction in TextDirection.values) {
        testWidgets('are reached beyond the text and in the gap, '
            '${language.name} ${direction.name}', (tester) async {
          var copied = 0;
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') copied++;
            return null;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              SystemChannels.platform,
              null,
            ),
          );
          await tester.pumpChat(
            chat(),
            look: FcLook(language, direction: direction),
          );
          final target = language == DesignLanguage.material ? 48.0 : 44.0;
          final icon = tester.getCenter(
            find.byIcon(
              FcIcon.copy.data(apple: language == DesignLanguage.glass),
            ),
          );
          final half = target / 2 - 1;
          for (final away in [
            Offset(-half, 0),
            Offset(half, 0),
            Offset(0, half),
          ]) {
            await tester.tapAt(icon + away);
            await tester.pump(const Duration(milliseconds: 400));
          }
          expect(copied, 3);
        });
      }
    }

    for (final look in const [
      FcLook(DesignLanguage.glass),
      FcLook(DesignLanguage.material),
    ]) {
      testWidgets('are high enough where the next message is close, '
          '${look.name}', (tester) async {
        var copied = 0;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') copied++;
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await tester.pumpChat(chat(gap: FcSpace.x2), look: look);
        final icon = tester.getCenter(
          find.byIcon(FcIcon.copy.data(apple: look.language.isApple)),
        );
        // The next message begins 24 below the middle of the button.
        const below = Offset(0, FcSpace.x6 - 1);
        final above = below - Offset(0, look.theme.target - 1);
        for (final away in [above, Offset.zero, below]) {
          await tester.tapAt(icon + away);
          await tester.pump(const Duration(milliseconds: 400));
        }
        expect(copied, 3);
      });
    }

    testWidgets('take no more air than their line', (tester) async {
      await tester.pumpChat(chat());
      final answer = tester.getRect(find.byType(FcReply));
      final text = tester.getRect(find.text('An answer', findRichText: true));
      expect(answer.bottom - text.bottom, lessThanOrEqualTo(40));
    });
  });
}
