import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tests that expect no obstacles only say something if each kind is found.
void main() {
  Future<void> show(WidgetTester tester, Widget child) =>
      tester.pumpFc(Center(child: child));

  const words = Text(
    'Choose another model',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 20),
  );

  testWidgets('a text that is cut', (tester) async {
    await show(tester, const SizedBox(width: 120, child: words));
    expect(tester.findObstacles(target: 0), ['Cut: Choose another model']);
  });

  testWidgets('a text that is cut in a button that says its name itself', (
    tester,
  ) async {
    await show(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: 'One',
            excludeSemantics: true,
            child: const SizedBox(width: 120, child: words),
          ),
          const ExcludeSemantics(child: SizedBox(width: 120, child: words)),
          // Nobody sees this one.
          const Offstage(child: SizedBox(width: 120, child: words)),
        ],
      ),
    );
    expect(tester.findObstacles(target: 0), [
      'Cut: Choose another model',
      'Cut: Choose another model',
    ]);
  });

  testWidgets('a word that is torn, but not one longer than a line', (
    tester,
  ) async {
    await show(
      tester,
      const SizedBox(
        width: 100,
        child: Text('Notifications', style: TextStyle(fontSize: 24)),
      ),
    );
    expect(tester.findObstacles(target: 0), [startsWith('Torn word: ')]);
    await show(
      tester,
      const Text('Notifications', style: TextStyle(fontSize: 90)),
    );
    expect(tester.findObstacles(target: 0), isEmpty);
  });

  testWidgets('a target that is too small, and one without a name', (
    tester,
  ) async {
    await show(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: 'Close',
            onTap: () {},
            child: const SizedBox.square(dimension: 47),
          ),
          Semantics(
            label: 'Send',
            onTap: () {},
            child: const SizedBox.square(dimension: 48),
          ),
          Semantics(
            container: true,
            onTap: () {},
            child: const SizedBox.square(dimension: 48),
          ),
        ],
      ),
    );
    expect(
      tester.findObstacles(target: 48),
      unorderedEquals([
        'Small target: “Close” 47.0 x 47.0',
        startsWith('No name: '),
      ]),
    );
  });

  testWidgets('a stop with nothing to say, and a button that does nothing', (
    tester,
  ) async {
    await show(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            container: true,
            customSemanticsActions: {
              const CustomSemanticsAction(label: 'Refresh'): () {},
            },
            child: const SizedBox.square(dimension: 48),
          ),
          Semantics(
            container: true,
            button: true,
            child: const Text('Plan\n2 of 4 done'),
          ),
          // It says that it cannot be used now.
          Semantics(
            container: true,
            button: true,
            enabled: false,
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    expect(
      tester.findObstacles(target: 48),
      unorderedEquals([startsWith('No name: '), 'Does nothing: “Plan”']),
    );
  });

  testWidgets('what is said twice', (tester) async {
    Widget stop(String label, {String? value, VoidCallback? onTap}) =>
        Semantics(
          container: true,
          label: label,
          value: value,
          onTap: onTap,
          child: const SizedBox.square(dimension: 48),
        );
    await show(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          stop('Thinking'),
          stop('Thinking'),
          stop('Speed\n1×', value: '1×'),
          stop('Memory', value: '24%'),
          stop('Memory', value: '30%'),
          // The name of a choice, and the choice.
          stop('Voice'),
          stop('Voice', onTap: () {}),
          stop('Add', onTap: () {}),
          stop('Add', onTap: () {}),
        ],
      ),
    );
    expect(tester.findObstacles(target: 0), [
      'Said twice: “Thinking”',
      'Said twice: “1×”',
      'Said twice: “Voice”',
    ]);
  });

  testWidgets('a text that can hardly be told from what is behind it', (
    tester,
  ) async {
    Text said(String text, int gray, double size) => Text(
      text,
      style: TextStyle(
        fontSize: size,
        color: Color.fromARGB(255, gray, gray, gray),
      ),
    );
    await show(
      tester,
      ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 3.5 : 1 is enough for large text only.
            said('Small and gray', 0x89, 14),
            said('Large and gray', 0x89, 30),
            said('Small and dark', 0x60, 14),
            // A symbol is a shape, not a word.
            const FcIconView(FcIcon.copy, size: 20, color: Color(0xFF898989)),
            const FcIconView(FcIcon.close, size: 20, color: Color(0xFFA0A0A0)),
            said('🪶', 0x60, 14),
          ],
        ),
      ),
    );
    expect(await tester.findFaintText(), [
      allOf(startsWith('Faint: 3.'), endsWith('“Small and gray”')),
      startsWith('Faint: 2.6'),
    ]);
  });

  testWidgets('what the keys miss', (tester) async {
    Widget button(String name, {bool byKeys = true}) => ExcludeFocus(
      excluding: !byKeys,
      child: FcButton(label: name, onPressed: () {}),
    );
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Files',
        slivers: [
          SliverList.list(
            children: [
              button('Open'),
              button('Open', byKeys: false),
              // The focus is around the button, and Return opens the card.
              Semantics(
                button: true,
                label: 'Budget',
                container: true,
                explicitChildNodes: true,
                onTap: () {},
                child: TappableSurface(
                  color: const Color(0xFFEEEEEE),
                  radius: 12,
                  onTap: () {},
                  child: SizedBox(
                    height: 120,
                    child: Center(child: button('Delete', byKeys: false)),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Quiet',
                container: true,
                onTap: () {},
                child: const Focus(
                  includeSemantics: false,
                  child: SizedBox(height: 60),
                ),
              ),
              // Something moves with every step.
              const SizedBox(height: 700),
              button('Last'),
            ],
          ),
        ],
      ),
      look: const FcLook(DesignLanguage.cupertino),
    );
    expect(await tester.findKeyGaps(most: 12), [
      'Not reached: “Open”',
      'Not reached: “Delete”',
      'Focus not seen: “Quiet”',
    ]);
  });
}
