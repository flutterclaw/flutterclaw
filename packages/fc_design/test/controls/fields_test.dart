import 'package:fc_design/fc_design.dart' show FcPage;
import 'package:fc_design/testing.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../app/support.dart' show AppTester;
import 'support.dart';

void main() {
  void clipboard(WidgetTester tester, String text) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' => {'text': text},
        'Clipboard.hasStrings' => {'value': true},
        _ => null,
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  EditableText editable(WidgetTester tester) =>
      tester.widget(find.byType(EditableText));

  onBoth('a secret is hidden, not learned, and shown on demand', (
    tester,
    look,
  ) async {
    await tester.pumpFc(
      const FcTextField(label: 'Key', secret: true),
      look: look,
    );
    await tester.enterText(find.byType(EditableText), 'sk-123');
    await tester.pumpAndSettle();
    var field = editable(tester);
    expect(field.obscureText, isTrue);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect(field.enableIMEPersonalizedLearning, isFalse);

    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    field = editable(tester);
    expect(field.obscureText, isFalse);
    expect(field.controller.text, 'sk-123');
    // Still a secret for the keyboard.
    expect(field.enableSuggestions, isFalse);
  });

  onBoth('a text begins where its language begins', (tester, look) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    await tester.pumpFc(
      FcTextField(label: 'Name', controller: text),
      look: look,
    );
    // What the text is laid out with: a field without letters is told nothing and
    // follows what is around it.
    TextDirection begins() => tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable
        .textDirection;
    expect(begins(), TextDirection.ltr);
    await tester.enterText(find.byType(EditableText), '12 مرحبا');
    await tester.pump();
    expect(begins(), TextDirection.rtl);
    expect(editable(tester).focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(EditableText), 'Hello مرحبا');
    await tester.pump();
    expect(begins(), TextDirection.ltr);
    text.text = '...';
    await tester.pump();
    expect(begins(), TextDirection.ltr);
    // In an app in Arabic it begins at the right until something else is typed.
    await pumpAgain(
      tester,
      FcTextField(label: 'Name', controller: text),
      look: FcLook(look.language, direction: TextDirection.rtl),
    );
    expect(begins(), TextDirection.rtl);
    await tester.enterText(find.byType(EditableText), 'Hello');
    await tester.pump();
    expect(begins(), TextDirection.ltr);
  });

  onBoth('codes, numbers and their hints run from left to right', (
    tester,
    look,
  ) async {
    /// The left edges of the characters.
    List<double> edges(
      List<TextBox> Function(TextSelection) boxes,
      int length,
    ) => [
      for (var at = 0; at < length; at++)
        boxes(TextSelection(baseOffset: at, extentOffset: at + 1)).single.left,
    ];
    final arabic = FcLook(look.language, direction: TextDirection.rtl);
    for (final (code, field) in [
      (
        '0 9 * * 1-5',
        const FcTextField(hint: '0 9 * * 1-5', autocorrect: false),
      ),
      (
        '-100123',
        const FcTextField(hint: '-100123', keyboardType: TextInputType.phone),
      ),
      (
        'sk-ant-…',
        const FcSection(
          children: [
            FcFieldRow(label: 'Key', hint: 'sk-ant-…', autocorrect: false),
          ],
        ),
      ),
    ]) {
      await pumpAgain(tester, field, look: arabic);
      await tester.pumpAndSettle();
      final middle = tester.getCenter(find.byType(EditableText)).dx;
      final typed = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      // Material shows the hint of a field with a label only while it is typed in.
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      final hint = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(code),
          matching: find.byType(RichText),
          matchRoot: true,
        ),
      );
      final shown = edges(hint.getBoxesForSelection, code.length);
      expect(shown, [...shown]..sort());
      expect(hint.localToGlobal(Offset(shown.last, 0)).dx, greaterThan(middle));

      await tester.enterText(find.byType(EditableText), code);
      await tester.pumpAndSettle();
      final written = edges(typed.getBoxesForSelection, code.length);
      expect(written, [...written]..sort());
      expect(
        typed.localToGlobal(Offset(written.last, 0)).dx,
        greaterThan(middle),
      );
    }
  });

  onBoth('paste is offered while it is empty and trims a key', (
    tester,
    look,
  ) async {
    clipboard(tester, '  sk-456\n');
    final changes = <String>[];
    await tester.pumpFc(
      FcTextField(secret: true, pasteButton: true, onChanged: changes.add),
      look: look,
    );
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(editable(tester).controller.text, 'sk-456');
    expect(changes, ['sk-456']);
    expect(editable(tester).focusNode.hasFocus, isTrue);
    expect(find.text('Paste'), findsNothing);
  });

  onBoth('an error takes the place of the help and does not move the text', (
    tester,
    look,
  ) async {
    final error = ValueNotifier<String?>(null);
    addTearDown(error.dispose);
    await tester.pumpFc(
      ValueListenableBuilder(
        valueListenable: error,
        builder: (context, value, _) => FcTextField(
          label: 'Address',
          help: 'Something like studio.local',
          error: value,
        ),
      ),
      look: look,
    );
    await tester.enterText(find.byType(EditableText), 'studio');
    await tester.pumpAndSettle();
    final before = tester.getRect(find.byType(EditableText));
    final state = tester.state(find.byType(EditableText));
    error.value = 'Nobody answers there.';
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(EditableText)), before);
    expect(tester.state(find.byType(EditableText)), same(state));
    expect(find.text('Something like studio.local'), findsNothing);
    expect(find.textContaining('Nobody answers there.'), findsOne);
    if (look.language == DesignLanguage.material) {
      final node = find.semantics
          .byLabel(RegExp('Nobody answers there.'))
          .evaluate()
          .first;
      expect(node, isSemantics(isLiveRegion: true));
    }
  });

  onBoth('it grows with its lines up to a limit', (tester, look) async {
    await tester.pumpFc(
      const Align(
        alignment: Alignment.topCenter,
        child: FcTextField(label: 'Personality', maxLines: 4),
      ),
      look: look,
    );
    double height() => tester.getSize(find.byType(EditableText)).height;
    final one = height();
    await tester.enterText(find.byType(EditableText), 'a\nb');
    await tester.pumpAndSettle();
    final two = height();
    expect(two, greaterThan(one * 1.8));
    await tester.enterText(find.byType(EditableText), 'a\nb\nc\nd\ne\nf\ng');
    await tester.pumpAndSettle();
    expect(height(), closeTo(one * 4, one * 0.5));
  });

  testWidgets('the name of a tall field is where its text begins', (
    tester,
  ) async {
    await tester.pumpFc(
      const Align(
        alignment: Alignment.topCenter,
        child: FcTextField(label: 'What to do', lines: 8),
      ),
      look: const FcLook(DesignLanguage.material),
    );
    final field = tester.getRect(find.byType(FcTextField));
    expect(
      tester.getCenter(find.text('What to do')).dy,
      lessThan(field.top + field.height / 4),
    );
  });

  onBoth('a hint that is longer than the field starts at its top', (
    tester,
    look,
  ) async {
    const hint = 'One\nTwo\nThree\nFour\nFive\nSix';
    await tester.pumpFc(
      const Align(
        alignment: Alignment.topCenter,
        child: FcTextField(hint: hint, lines: 2, maxLines: 9),
      ),
      look: look,
    );
    final field = tester.getRect(find.byType(FcTextField));
    expect(tester.getRect(find.text(hint)).top - field.top, lessThan(24));
  });

  onBoth('return submits, and autofill hints reach the system', (
    tester,
    look,
  ) async {
    final submitted = <String>[];
    await tester.pumpFc(
      FcTextField(
        autofillHints: const [AutofillHints.url],
        textInputAction: TextInputAction.go,
        onSubmitted: submitted.add,
      ),
      look: look,
    );
    await tester.enterText(find.byType(EditableText), 'studio.local');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(submitted, ['studio.local']);
    final autofill = tester.testTextInput.setClientArgs!['autofill'] as Map;
    expect(autofill['hints'], [AutofillHints.url]);
  });

  onBoth('a search can be emptied and keeps the focus', (tester, look) async {
    final changes = <String>[];
    await tester.pumpFc(
      FcSearchField(hint: 'Search skills', onChanged: changes.add),
      look: look,
    );
    await tester.enterText(find.byType(EditableText), 'mail');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FcIconButton));
    await tester.pumpAndSettle();
    expect(changes, ['mail', '']);
    expect(editable(tester).focusNode.hasFocus, isTrue);
    expect(find.byType(FcIconButton), findsNothing);
  });

  onBoth('a controller can come and go without losing the text', (
    tester,
    look,
  ) async {
    final own = TextEditingController(text: 'Molty');
    addTearDown(own.dispose);
    final controller = ValueNotifier<TextEditingController?>(own);
    addTearDown(controller.dispose);
    await tester.pumpFc(
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => FcTextField(controller: value),
      ),
      look: look,
    );
    controller.value = null;
    await tester.pumpAndSettle();
    expect(editable(tester).controller.text, 'Molty');
    await tester.enterText(find.byType(EditableText), 'Vera');
    expect(own.text, 'Molty');
    controller.value = own;
    await tester.pumpAndSettle();
    expect(editable(tester).controller, same(own));
  });

  group('What is wrong with a field comes into view', () {
    final server = ValueNotifier<String?>(null);
    final key = ValueNotifier<String?>(null);
    tearDown(() => server.value = key.value = null);

    Widget field(String label, ValueNotifier<String?> error) =>
        SliverToBoxAdapter(
          child: ValueListenableBuilder(
            valueListenable: error,
            builder: (context, error, _) => FcSection(
              children: [FcFieldRow(label: label, error: error)],
            ),
          ),
        );

    Widget form({required double between}) => FcPage(
      title: 'Your own server',
      grouped: true,
      bottom: FcButton(label: 'Connect', onPressed: () {}),
      slivers: [
        field('Address', server),
        SliverToBoxAdapter(child: SizedBox(height: between)),
        field('Key', key),
      ],
    );

    onBoth('from under the button above the keyboard', (tester, look) async {
      await tester.pumpFcApp(home: form(between: 360), look: look);
      await tester.raiseKeyboard(300);
      final button = tester.getRect(find.byType(FcButton)).top;
      expect(tester.getRect(find.text('Key')).bottom, greaterThan(button));

      key.value = 'It asks for a key';
      await tester.pumpAndSettle();
      final line = tester.getRect(find.text('It asks for a key'));
      expect(line.bottom, lessThan(button));
      expect(tester.getRect(find.text('Key')).bottom, lessThan(line.top));
    });

    onBoth('and the first one of several', (tester, look) async {
      await tester.pumpFcApp(home: form(between: 900), look: look);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      server.value = 'Nothing answers there';
      key.value = 'It asks for a key';
      await tester.pumpAndSettle();
      final area = Offset.zero & look.size;
      expect(
        area.contains(tester.getCenter(find.text('Nothing answers there'))),
        isTrue,
      );
    });
  });

  testWidgets('a value of iOS stands at the end of its row', (tester) async {
    var middle = 0.0;
    Future<Rect> typed(TextDirection direction) async {
      await tester.pumpFc(
        const FcSection(
          children: [FcFieldRow(label: 'Interval', isValue: true)],
        ),
        look: FcLook(DesignLanguage.cupertino, direction: direction),
      );
      middle = tester.getCenter(find.byType(FcSection)).dx;
      await tester.enterText(find.byType(EditableText), '30');
      await tester.pumpAndSettle();
      final render = tester.state<EditableTextState>(find.byType(EditableText));
      final box = render.renderEditable;
      final selected = box.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 2),
      );
      return selected.single.toRect().shift(box.localToGlobal(Offset.zero));
    }

    expect((await typed(TextDirection.ltr)).left, greaterThan(middle));
    expect((await typed(TextDirection.rtl)).right, lessThan(middle));
  });

  onBoth('large text shows the whole hint, and the page stays still', (
    tester,
    look,
  ) async {
    const hint = '192.168.1.20 or studio.ts.net';
    final large = FcLook(look.language, textScale: 2);
    for (final (name, field) in [
      ('text', const FcTextField(hint: hint, pasteButton: true)),
      (
        'label',
        const FcTextField(
          label: 'Address, link or code',
          hint: hint,
          pasteButton: true,
        ),
      ),
      ('row', const FcFieldRow(label: 'Address', hint: hint)),
      ('search', const FcSearchField(hint: 'Chats, agents')),
    ]) {
      await pumpAgain(
        tester,
        SizedBox(width: 330, child: Center(child: field)),
        look: large,
      );
      expect(tester.findObstacles(target: 0), isEmpty, reason: name);
      if (name != 'search') {
        // No address is torn, however narrow the field is.
        final words = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(hint),
            matching: find.byType(RichText),
            matchRoot: true,
          ),
        );
        expect(
          words
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: hint.indexOf(' ')),
              )
              .map((box) => box.top.round())
              .toSet(),
          hasLength(1),
          reason: name,
        );
      }
      final height = tester.getSize(find.byWidget(field)).height;
      // A tap anywhere on the words begins to write.
      final words = find.text(name == 'search' ? 'Chats, agents' : hint);
      await tester.tapAt(
        tester.getRect(words).bottomLeft + const Offset(8, -8),
      );
      await tester.pumpAndSettle();
      expect(editable(tester).focusNode.hasFocus, isTrue, reason: name);
      await tester.enterText(find.byType(EditableText), 'x');
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byWidget(field)).height, height, reason: name);
    }
  });

  onBoth('a long address is whole in large text, and stays one line of text', (
    tester,
    look,
  ) async {
    const address = 'http://studio.local:9119/of/the/office';
    final sent = <String>[];
    for (final (name, field) in [
      ('text', FcTextField(pasteButton: true, onSubmitted: sent.add)),
      (
        'row',
        FcFieldRow(
          label: 'Address',
          pasteButton: true,
          keyboardType: TextInputType.url,
          onSubmitted: sent.add,
        ),
      ),
    ]) {
      await pumpAgain(
        tester,
        SizedBox(width: 330, child: Center(child: field)),
        look: FcLook(look.language, textScale: 2),
      );
      sent.clear();
      clipboard(tester, '$address\n');
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(editable(tester).controller.text, address, reason: name);
      final text = tester.state<EditableTextState>(find.byType(EditableText));
      expect(text.renderEditable.maxScrollExtent, 0, reason: name);
      // Return sends it, as in a field of one line.
      await tester.enterText(find.byType(EditableText), 'http://studio\n:9119');
      expect(editable(tester).controller.text, 'http://studio:9119');
      expect(
        tester.testTextInput.setClientArgs!['inputAction'],
        'TextInputAction.done',
        reason: name,
      );
      expect(
        (tester.testTextInput.setClientArgs!['inputType']! as Map)['name'],
        name == 'row' ? 'TextInputType.url' : 'TextInputType.text',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect(sent, ['http://studio:9119'], reason: name);
    }
  });

  onBoth('a search stays one line high between its symbols', (
    tester,
    look,
  ) async {
    // As wide as it may be in the font of tests, where all letters are square.
    const hint = 'Chats and agents';
    for (final scale in [2.0, 3.1]) {
      await pumpAgain(
        tester,
        const SizedBox(
          width: 361,
          child: Center(child: FcSearchField(hint: hint)),
        ),
        look: FcLook(look.language, textScale: scale),
      );
      expect(tester.findObstacles(target: 0), isEmpty, reason: '$scale');
      final field = tester.getRect(find.byType(FcSearchField));
      final said = tester.getRect(find.text(hint));
      // It is smaller and stands on the line of what is typed.
      expect(said.center.dy, closeTo(field.center.dy, 8), reason: '$scale');
      await tester.enterText(find.byType(EditableText), 'Molty');
      await tester.pumpAndSettle();
      final typed = tester.getRect(find.byType(EditableText));
      expect(typed.center.dy, closeTo(field.center.dy, 3), reason: '$scale');
    }
  });

  testWidgets('an address is whole beside the button that pastes', (
    tester,
  ) async {
    await tester.pumpFc(
      const SizedBox(
        width: 361,
        child: Center(
          child: FcTextField(
            icon: FcIcon.link,
            hint: '192.168.1.20 or studio.ts.net',
            pasteButton: true,
          ),
        ),
      ),
      look: const FcLook(DesignLanguage.glass, textScale: 2),
    );
    expect(tester.findObstacles(target: 0), isEmpty);
  });
}
