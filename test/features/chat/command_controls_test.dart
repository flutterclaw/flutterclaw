import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/views/command_controls.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

const _asking = RunningCommand(
  id: 'run-1',
  command: 'apk del git',
  takesInput: true,
  output: '(1/2) Purging git\nDo you want to continue [Y/n]? ',
);

const _ofUser = RunningCommand(
  id: 'run-4',
  command: 'python3 -i',
  takesInput: true,
  isOfUser: true,
  output: 'Python 3.12.13 on linux\n>>> 2 + 2\n4\n>>> ',
);

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  FakeChat chatOf(TestApp app, {StepState state = StepState.running}) =>
      app.chatNamed('Trip to Lisbon')..show(
        Timeline(
          state: TimelineState.current,
          items: [
            const UserMessage(id: 'm', text: 'Remove git.'),
            Work(
              id: 'w',
              isRunning: true,
              entries: [
                ToolStep(
                  id: 's',
                  tool: 'terminal',
                  arguments: const {'command': 'apk del git'},
                  state: state,
                ),
              ],
            ),
          ],
        ),
      );

  Future<FakeChat> open(WidgetTester tester, RunningCommand command) async {
    final chat = chatOf(app);
    app.thisPhone.shellCommands.set(chat.ref.chatId, [command]);
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    // The work goes on, so nothing ever comes to rest.
    await tester.play(const Duration(seconds: 1));
    return chat;
  }

  Future<void> press(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.play(const Duration(milliseconds: 300));
  }

  testWidgets('what a command asks is shown, and answered', (tester) async {
    await open(tester, _asking);
    expect(
      find.textContaining('Do you want to continue', findRichText: true),
      findsOneWidget,
    );
    await tester.enterText(find.byType(EditableText).first, 'n');
    await press(tester, 'Send');
    expect(app.thisPhone.calls, contains('type run-1 n\n'));
    expect(find.text('n'), findsNothing);
    await press(tester, 'Done typing');
    await press(tester, 'Stop command');
    expect(app.thisPhone.calls, containsAll(['end input run-1', 'stop run-1']));
  });

  testWidgets('a command that asks nothing can be stopped after a while', (
    tester,
  ) async {
    await open(
      tester,
      const RunningCommand(
        id: 'run-2',
        command: 'npm install',
        output: 'added 12 packages\n',
      ),
    );
    expect(find.text('Stop command'), findsNothing);
    await tester.play(const Duration(seconds: 3));
    expect(
      find.textContaining('added 12 packages', findRichText: true),
      findsOneWidget,
    );
    expect(find.byType(FcTextField), findsNothing);
    await press(tester, 'Stop command');
    expect(app.thisPhone.calls, contains('stop run-2'));
  });

  testWidgets('a password is hidden while it is typed', (tester) async {
    await open(
      tester,
      const RunningCommand(
        id: 'run-3',
        command: 'ssh desk',
        takesInput: true,
        output: "ana@desk's password: ",
      ),
    );
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.obscureText, isTrue);
  });

  testWidgets('a command of the user has a field as well', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon');
    app.thisPhone.shellCommands.set(chat.ref.chatId, const [_ofUser]);
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    await tester.play(const Duration(seconds: 2));
    await tester.enterText(find.byType(EditableText).first, '6 * 7');
    // The one of the message field is a picture.
    await press(tester, 'Send');
    expect(app.thisPhone.calls, contains('type run-4 6 * 7\n'));
  });

  for (final look in [...smallLooks, AppLooks.smallest]) {
    final size = look == AppLooks.smallest ? ' smallest' : '';
    testWidgets('a command of the user, ${look.name}$size', (tester) async {
      final chat = app.chatNamed('Trip to Lisbon');
      app.thisPhone.shellCommands.set(chat.ref.chatId, const [_ofUser]);
      await app.pump(
        tester,
        at: chatAt(chat.ref),
        look: look,
        settle: false,
        picture: true,
      );
      await tester.play(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await tester.shoot('chat/command of user ${look.name}$size');
    });
  }

  testWidgets('what is over is gone', (tester) async {
    final chat = await open(tester, _asking);
    app.thisPhone.shellCommands.set(chat.ref.chatId, const []);
    await tester.play(const Duration(milliseconds: 300));
    expect(find.text('Stop command'), findsNothing);
    chatOf(app, state: StepState.done);
    await tester.play(const Duration(milliseconds: 300));
    expect(find.byType(CommandControls), findsNothing);
  });

  for (final look in [...smallLooks, AppLooks.glassDark, AppLooks.smallest]) {
    final size = look == AppLooks.smallest ? ' smallest' : '';
    testWidgets('a command that asks, ${look.name}$size', (tester) async {
      final chat = chatOf(app);
      app.thisPhone.shellCommands.set(chat.ref.chatId, [_asking]);
      await app.pump(
        tester,
        at: chatAt(chat.ref),
        look: look,
        settle: false,
        picture: true,
      );
      await tester.play(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await tester.shoot('chat/command asks ${look.name}$size');
    });
  }
}
