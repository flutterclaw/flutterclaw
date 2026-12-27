import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/composer/pill.dart';
import 'package:fc_design/src/chat/composer/role.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _looks = [
  FcLook(DesignLanguage.cupertino),
  FcLook(DesignLanguage.material),
];

/// A composer whose messages are collected.
class _Host extends StatefulWidget {
  const _Host({
    required this.controller,
    this.working = false,
    this.canSteer = true,
    this.complete,
    this.onLongPaste,
    this.onPaste,
    this.dictation,
  });

  final FcComposerController controller;
  final bool working;
  final bool canSteer;
  final FcComplete? complete;
  final FcAttachment? Function(String text)? onLongPaste;
  final Future<bool> Function()? onPaste;
  final FcDictation? dictation;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final sent = <(String, FcSendMode)>[];
  late bool working = widget.working;
  var stops = 0;
  var talks = 0;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: FcComposer(
      controller: widget.controller,
      hint: 'Ask Molty anything',
      onSend: (draft, mode) => setState(() {
        sent.add((draft.text, mode));
        working = true;
      }),
      working: working,
      canSteer: widget.canSteer,
      onStop: () => setState(() {
        stops++;
        working = false;
      }),
      onTalk: () => talks++,
      onDictate: () {},
      dictation: widget.dictation,
      pill: FcComposerPill(label: 'Sonnet · High', onTap: () {}),
      complete: widget.complete,
      onLongPaste: widget.onLongPaste,
      onPaste: widget.onPaste,
    ),
  );
}

void main() {
  late FcComposerController controller;
  setUp(() => controller = FcComposerController());
  tearDown(() => controller.dispose());

  _HostState host(WidgetTester tester) => tester.state(find.byType(_Host));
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
        _Host(controller: controller),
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
        await tester.pumpChat(_Host(controller: controller), look: look);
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
          _Host(controller: controller, working: true),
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
              width: 220,
              child: ComposerPill(
                FcComposerPill(
                  label: 'A model with a very long name',
                  detail: 'High',
                  onTap: () {},
                ),
              ),
            ),
          ),
          look: FcLook(look.language, textScale: 2),
        );
        expect(tester.takeException(), isNull);
        final effort = tester.renderObject<RenderParagraph>(
          find.text('High', findRichText: true).last,
        );
        expect(effort.didExceedMaxLines, isFalse);
        expect(button('A model with a very long name · High'), findsOneWidget);
      });

      testWidgets('steers with a tap and queues with a long press', (
        tester,
      ) async {
        await tester.pumpChat(
          _Host(controller: controller, working: true),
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
        await tester.pumpChat(_Host(controller: controller), look: look);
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

  testWidgets('Enter sends, Shift with Enter does not, Control waits', (
    tester,
  ) async {
    await tester.pumpChat(_Host(controller: controller, working: true));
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
      _Host(controller: controller, working: true, canSteer: false),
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
    await tester.pumpChat(_Host(controller: controller));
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
      _Host(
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
      _Host(controller: controller, onPaste: () async => hasPicture),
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

  testWidgets('offers commands and mentions, with the keyboard too', (
    tester,
  ) async {
    const commands = [
      FcCompletion(label: '/model', insert: '/model', section: 'Commands'),
      FcCompletion(label: '/compact', insert: '/compact', sends: true),
      FcCompletion(label: '/mood', insert: '/mood', section: 'Skills'),
    ];
    await tester.pumpChat(
      _Host(
        controller: controller,
        complete: (query) => switch (query.kind) {
          FcCompletionKind.command => [
            for (final one in commands)
              if (one.label.startsWith('/${query.text}')) one,
          ],
          FcCompletionKind.mention => Future.value([
            const FcCompletion(label: 'report.pdf', insert: '@report.pdf'),
          ]),
        },
      ),
    );
    await tester.enterText(field, '/mo');
    await tester.pumpAndSettle();
    expect(find.text('/model'), findsOneWidget);
    expect(find.text('/compact'), findsNothing);
    expect(
      tester.getBottomLeft(find.text('/mood')).dy,
      lessThan(tester.getTopLeft(find.byType(FcGlassSurface)).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.text.text, '/mood ');
    expect(find.text('/mood'), findsNothing);
    expect(host(tester).sent, isEmpty);

    await tester.enterText(field, 'Read @re');
    await tester.pumpAndSettle();
    await tester.tap(find.text('report.pdf'));
    await tester.pumpAndSettle();
    expect(controller.text.text, 'Read @report.pdf ');
    expect(controller.focusNode.hasFocus, isTrue);

    await tester.enterText(field, 'Read @re');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('report.pdf'), findsNothing);

    await tester.enterText(field, '/comp');
    await tester.pumpAndSettle();
    await tester.tap(find.text('/compact'));
    await tester.pump(const Duration(seconds: 1));
    expect(host(tester).sent, [('/compact', FcSendMode.now)]);
  });

  test('knows which word is being written', () {
    FcCompletionQuery? at(String text) => FcCompletionQuery.at(
      TextEditingValue(
        text: text.replaceFirst('|', ''),
        selection: TextSelection.collapsed(offset: text.indexOf('|')),
      ),
    );
    expect(at('/|')?.kind, FcCompletionKind.command);
    expect(at('/mo|del')?.text, 'mo');
    expect(at('see /mo|'), isNull);
    expect(at('/model x|'), isNull);
    expect(at('ask @an|')?.range, const TextRange(start: 4, end: 7));
    expect(at('ana@exa|'), isNull);
  });

  testWidgets('dictation covers the text and leaves it alone', (tester) async {
    final level = ValueNotifier<double>(0.5);
    addTearDown(level.dispose);
    var done = 0;
    controller.draft = const FcDraft(text: 'Tomorrow');
    await tester.pumpChat(
      _Host(
        controller: controller,
        dictation: FcDictation(
          level: level,
          text: 'call Ana',
          onDone: () => done++,
          onCancel: () {},
        ),
      ),
    );
    expect(find.text('call Ana'), findsOneWidget);
    expect(button('Send').hitTestable(), findsNothing);
    expect(find.semantics.byLabel('Send'), findsNothing);
    await tester.tap(button('Stop dictating'));
    expect(done, 1);
    controller.insert('call Ana');
    expect(controller.draft.text, 'Tomorrow call Ana');
    await tester.pumpAndSettle();
    level.value = 0.8;
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a file that is not ready holds the message back', (
    tester,
  ) async {
    controller.draft = const FcDraft(text: 'Look');
    const file = FcAttachment(
      id: 'f',
      name: 'a.pdf',
      kind: FcAttachmentKind.document,
      progress: 0.4,
    );
    controller.attach(file);
    await tester.pumpChat(_Host(controller: controller));
    await tester.tap(button('Send'));
    expect(host(tester).sent, isEmpty);
    controller.attach(
      const FcAttachment(
        id: 'f',
        name: 'a.pdf',
        kind: FcAttachmentKind.document,
      ),
    );
    await tester.pump();
    expect(controller.attachments, hasLength(1));
    await tester.tap(button('Send'));
    await tester.pump(const Duration(seconds: 1));
    expect(host(tester).sent, hasLength(1));
  });

  testWidgets('a screen reader finds every way to send', (tester) async {
    final handle = tester.ensureSemantics();
    controller.draft = const FcDraft(text: 'Hi');
    await tester.pumpChat(_Host(controller: controller, working: true));
    final data = tester.getSemantics(button('Send')).getSemanticsData();
    expect(data.hint, 'Sends without stopping the reply');
    expect(
      [
        for (final id in data.customSemanticsActionIds!)
          CustomSemanticsAction.getAction(id)!.label,
      ],
      ['Steer now', 'Send after this'],
    );
    expect(button('Sonnet · High'), findsOneWidget);
    expect(button('Dictate'), findsOneWidget);
    expect(button('Add'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the queue can be edited, resumed and discarded', (tester) async {
    final calls = <String>[];
    Widget strip({required bool paused}) => FcQueueStrip(
      messages: const [
        FcQueued(id: '1', text: 'First'),
        FcQueued(id: '2', text: 'Second'),
      ],
      paused: paused,
      onEdit: (id) => calls.add('edit $id'),
      onDelete: (id) => calls.add('delete $id'),
      onSendNow: (id) => calls.add('now $id'),
      onResume: () => calls.add('resume'),
      onDiscard: () => calls.add('discard'),
    );
    await tester.pumpChat(strip(paused: false));
    expect(find.text('First'), findsNothing);
    await tester.tap(find.text('2 queued'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second'));
    await tester.tap(button('More').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send now'));
    await tester.pumpAndSettle();
    expect(calls, ['edit 2', 'now 1']);

    await tester.pumpChat(strip(paused: true));
    expect(find.text('First'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    await tester.tap(find.text('Discard'));
    expect(calls.skip(2), ['resume', 'discard']);
  });
}
