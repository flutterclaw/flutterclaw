import 'package:fc_design/fc_design.dart';
import 'package:fc_design/src/chat/composer/dock.dart';
import 'package:fc_design/src/chat/composer/layout.dart';
import 'package:fc_design/src/chat/composer/pill.dart';
import 'package:fc_design/src/chat/composer/round_button.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'composer_host.dart';
import 'support.dart';

void main() {
  late FcComposerController controller;
  setUp(() => controller = FcComposerController());
  tearDown(() => controller.dispose());

  ComposerHostState host(WidgetTester tester) =>
      tester.state(find.byType(ComposerHost));
  Finder button(String label) => find.bySemanticsLabel(label);
  final field = find.byType(EditableText);

  testWidgets('a letter builds the field and no button', (tester) async {
    await tester.pumpChat(ComposerHost(controller: controller));
    await tester.enterText(field, 'It is');
    await tester.pumpAndSettle();
    final built = <Type>[];
    debugOnRebuildDirtyWidget = (element, _) =>
        built.add(element.widget.runtimeType);
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.enterText(field, 'It is r');
    await tester.pump(const Duration(milliseconds: 100));
    debugOnRebuildDirtyWidget = null;
    expect(built, isNotEmpty);
    expect(built, isNot(contains(ComposerFrame)));
    expect(built, isNot(contains(RoundButton)));
    expect(built, isNot(contains(ComposerLayout)));
    expect(built, isNot(contains(ComposerPill)));
  });

  testWidgets('a text begins where its language begins', (tester) async {
    for (final look in FcLook.basics) {
      controller.text.clear();
      await tester.pumpChat(ComposerHost(controller: controller), look: look);
      TextDirection begins() =>
          tester.state<EditableTextState>(field).renderEditable.textDirection;
      expect(begins(), TextDirection.ltr);
      await tester.enterText(field, '12 مرحبا');
      await tester.pump();
      expect(begins(), TextDirection.rtl);
      expect(controller.focusNode.hasFocus, isTrue);
      await tester.enterText(field, 'Hello مرحبا');
      await tester.pump();
      expect(begins(), TextDirection.ltr);
    }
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
      ComposerHost(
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
      ComposerHost(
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
    await tester.pumpChat(ComposerHost(controller: controller));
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

  testWidgets('a touch next to the text goes to the field', (tester) async {
    await tester.pumpChat(ComposerHost(controller: controller));
    final capsule = tester.getRect(find.byType(FcGlassSurface));
    await tester.tapAt(capsule.topCenter + const Offset(0, 1.5));
    await tester.pumpAndSettle();
    expect(controller.focusNode.hasFocus, isTrue);
  });

  testWidgets('a screen reader finds every way to send', (tester) async {
    final handle = tester.ensureSemantics();
    controller.draft = const FcDraft(text: 'Hi');
    await tester.pumpChat(ComposerHost(controller: controller, working: true));
    final data = tester.getSemantics(button('Send')).getSemanticsData();
    expect(data.hint, 'Sends without stopping the reply');
    expect(
      [
        for (final id in data.customSemanticsActionIds!)
          CustomSemanticsAction.getAction(id)!.label,
      ],
      ['Steer now', 'Send after this'],
    );
    expect(button('Sonnet 5.6 · High'), findsOneWidget);
    expect(button('Dictate'), findsOneWidget);
    expect(button('Add'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('for a screen reader the field is next to the buttons', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    controller.draft = const FcDraft(text: 'Hi');
    await tester.pumpChat(ComposerHost(controller: controller));
    for (
      SemanticsNode? node = tester.getSemantics(button('Send'));
      node != null;
      node = node.parent
    ) {
      expect(node.getSemanticsData().flagsCollection.isTextField, isFalse);
    }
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
