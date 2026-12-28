import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show Material, TextSelectionToolbar;

/// Cut, Copy and Paste on Android.
void main() {
  late TextEditingController text;
  late FcComposerController composer;
  late ValueNotifier<bool> isSelecting;
  setUp(() {
    text = TextEditingController(text: 'Lisbon');
    composer = FcComposerController()..text.text = 'Lisbon';
    isSelecting = ValueNotifier(false);
  });
  tearDown(() {
    text.dispose();
    composer.dispose();
    isSelecting.dispose();
  });

  final texts = <String, Widget Function()>{
    'a field': () => FcTextField(controller: text),
    'a row': () => FcFieldRow(label: 'Name', controller: text),
    'a search': () => FcSearchField(hint: 'Search', controller: text),
    'the composer': () =>
        FcComposer(controller: composer, hint: 'Ask Molty', onSend: (_, _) {}),
    'a message': () => ValueListenableBuilder(
      valueListenable: isSelecting,
      builder: (_, isSelecting, child) =>
          FcSelectable(selecting: isSelecting, child: child!),
      child: const Text('Lisbon'),
    ),
  };

  Color groundOf(WidgetTester tester) => tester
      .widget<Material>(
        find
            .descendant(
              of: find.byType(TextSelectionToolbar),
              matching: find.byType(Material),
            )
            .first,
      )
      .color!;

  Future<Color> open(WidgetTester tester) async {
    final field = find.byType(EditableText);
    if (field.evaluate().isNotEmpty) {
      await tester.longPressAt(tester.getTopLeft(field) + const Offset(8, 8));
    } else {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      // As from the menu of a message.
      isSelecting.value = true;
    }
    await tester.pumpAndSettle();
    return groundOf(tester);
  }

  for (final look in const [
    FcLook(DesignLanguage.material),
    FcLook(DesignLanguage.material, brightness: Brightness.dark),
  ]) {
    for (final MapEntry(key: name, value: build) in texts.entries) {
      testWidgets('the menu of $name stands out, ${look.name}', (tester) async {
        Copied(tester, text: 'copied');
        await tester.pumpFc(
          Center(
            child: AgentTint(hue: AgentHue.coral, child: build()),
          ),
          look: look,
        );
        final colors = look.theme.colors;
        final ground = await open(tester);
        expect(ground, isNot(colors.page));
        // Of the composer.
        expect(ground, isNot(colors.raised));
        final word = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('Copy'),
            matching: find.byType(RichText),
          ),
        );
        expect(word.text.style!.color, colors.text);
        if (colors.isDark) {
          expect(
            ground.computeLuminance(),
            greaterThan(colors.raised.computeLuminance()),
          );
        }
      });
    }
  }

  testWidgets('it is lighter than a dark sheet', (tester) async {
    Copied(tester, text: 'copied');
    late BuildContext page;
    late FcColors ofSheet;
    await tester.pumpFc(
      Builder(
        builder: (context) {
          page = context;
          return const SizedBox.expand();
        },
      ),
      look: const FcLook(DesignLanguage.material, brightness: Brightness.dark),
    );
    showFcSheet<void>(
      page,
      builder: (context) => Builder(
        builder: (context) {
          ofSheet = context.colors;
          return FcTextField(controller: text);
        },
      ),
    ).ignore();
    await tester.pumpAndSettle();
    final ground = await open(tester);
    expect(
      ground.computeLuminance(),
      greaterThan(ofSheet.raised.computeLuminance()),
    );
  });
}
