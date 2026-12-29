import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Windows that the keyboard leaves little of, and how high it is.
const _tight = [
  (
    FcLook(
      DesignLanguage.material,
      size: Size(915, 412),
      padding: EdgeInsets.only(top: 24, left: 48),
    ),
    220.0,
  ),
  (
    FcLook(
      DesignLanguage.glass,
      size: Size(852, 393),
      padding: EdgeInsets.only(left: 59, right: 59, bottom: 21),
    ),
    209.0,
  ),
  (
    FcLook(
      DesignLanguage.glass,
      size: Size(852, 393),
      textScale: 2,
      padding: EdgeInsets.only(left: 59, right: 59, bottom: 21),
    ),
    209.0,
  ),
  (FcLook(DesignLanguage.cupertino, size: Size(667, 375)), 206.0),
  (
    FcLook(
      DesignLanguage.material,
      size: Size(320, 569),
      textScale: 2,
      padding: EdgeInsets.only(top: 24),
    ),
    250.0,
  ),
];

void main() {
  late FcComposerController controller;
  setUp(() => controller = FcComposerController());
  tearDown(() => controller.dispose());

  final field = find.byType(EditableText);

  Future<void> open(
    WidgetTester tester,
    FcLook look,
    double keyboard, {
    List<Widget> above = const [],
    FcAudience? audience,
    bool isWriting = true,
  }) async {
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Molty',
        subtitle: 'This phone',
        bottom: FcComposer(
          controller: controller,
          hint: 'Ask Molty anything',
          onSend: (_, _) {},
          onTalk: () {},
          onDictate: () {},
          above: above,
          audience: audience,
          pill: FcComposerPill(label: 'Sonnet', detail: 'High', onTap: () {}),
        ),
        child: FcTranscript(
          ids: const ['1'],
          itemBuilder: (_, _) => const FcReply(agent: 'Molty', text: 'Hello.'),
        ),
      ),
      look: look,
    );
    if (!isWriting) return;
    await tester.tap(field);
    tester.view.viewInsets = FakeViewPadding(
      bottom: keyboard * tester.view.devicePixelRatio,
    );
    await tester.pumpAndSettle();
  }

  for (final (look, keyboard) in _tight) {
    testWidgets('what is written keeps clear of the keyboard and the bar, '
        '${look.name}', (tester) async {
      await open(tester, look, keyboard);
      final end = look.size.height - keyboard;
      for (final lines in [1, 3, 12]) {
        await tester.enterText(field, List.filled(lines, 'words').join('\n'));
        await tester.pumpAndSettle();
        await tester.shoot('chat/composer_room_${look.name}_$lines');
        final send = tester.getRect(find.bySemanticsLabel('Send'));
        expect(send.bottom, lessThanOrEqualTo(end), reason: '$lines lines');
        expect(
          find.bySemanticsLabel('Send').hitTestable(),
          findsOne,
          reason: '$lines lines',
        );
        expect(
          tester.getRect(field).top,
          greaterThan(tester.getRect(find.text('This phone')).bottom),
          reason: '$lines lines',
        );
      }
    });
  }

  for (final (look, keyboard) in _tight) {
    testWidgets('who gets the answer is always there, ${look.name}', (
      tester,
    ) async {
      await open(
        tester,
        look,
        keyboard,
        above: [
          for (var i = 0; i < 3; i++)
            const FcConnectionStrip(text: 'Something this phone has to say'),
        ],
        audience: FcAudience(
          label: 'Answer also to Ana on WhatsApp',
          hint: 'Who gets the answer',
          isShared: true,
          choices: [FcAction(label: 'Only here', onSelected: () {})],
        ),
      );
      await tester.enterText(field, List.filled(12, 'words').join('\n'));
      await tester.pumpAndSettle();
      await tester.shoot('chat/composer_audience_${look.name}');
      final line = find.text('Answer also to Ana on WhatsApp');
      expect(line.hitTestable(), findsOne);
      final title = tester.getRect(find.text('This phone'));
      expect(tester.getRect(line).top, greaterThan(title.bottom));
      expect(find.bySemanticsLabel('Send').hitTestable(), findsOne);
      expect(
        tester.getRect(find.bySemanticsLabel('Send')).bottom,
        lessThanOrEqualTo(look.size.height - keyboard),
      );
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.text('Only here'), findsOne);
    });
  }

  for (final (height, isLow) in [(393.0, true), (768.0, false)]) {
    testWidgets('a wide window that is $height high shows '
        '${isLow ? 'only the text' : 'all buttons'} at rest', (tester) async {
      await open(
        tester,
        FcLook(DesignLanguage.glass, size: Size(852, height)),
        0,
        isWriting: false,
      );
      expect(find.bySemanticsLabel('Dictate'), isLow ? findsNothing : findsOne);
    });
  }

  testWidgets('what stands above gives way to what is written', (tester) async {
    final (look, keyboard) = _tight.last;
    await open(
      tester,
      look,
      keyboard,
      above: [
        for (var i = 0; i < 3; i++)
          FcConnectionStrip(
            icon: FcIcon.offline,
            text: 'Something long that this phone has to say about itself',
            action: 'Try again',
            onAction: () {},
          ),
      ],
    );
    await tester.enterText(field, List.filled(12, 'words').join('\n'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Send').hitTestable(), findsOne);
  });

  testWidgets('keeps the words and the keyboard when the phone is turned', (
    tester,
  ) async {
    final (look, keyboard) = _tight.first;
    await open(tester, look, keyboard);
    await tester.enterText(field, 'words');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Dictate'), findsNothing);
    tester.view.physicalSize = tester.view.physicalSize.flipped;
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Dictate'), findsOne);
    expect(controller.text.text, 'words');
    expect(controller.focusNode.hasFocus, isTrue);
  });
}
