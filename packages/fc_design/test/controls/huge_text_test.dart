import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The largest text of iOS on a phone, where one word can need the whole line.
void main() {
  late BuildContext page;
  final places = <String, Widget>{
    'something that is not there': FcEmpty(
      icon: FcIcon.warning,
      title: 'Something went wrong.',
      action: 'Try again',
      onAction: () {},
    ),
    'a request': SingleChildScrollView(
      child: FcApprovalCard(
        title: '“OpenClaw for iPad” wants to use your agents',
        preview: const FcTextPreview('Molty'),
        onAllow: () {},
        onDeny: () {},
      ),
    ),
    'a question': Builder(
      builder: (context) {
        page = context;
        return const SizedBox.expand();
      },
    ),
  };
  for (final language in DesignLanguage.values) {
    for (final MapEntry(key: name, value: place) in places.entries) {
      testWidgets('no word is torn in $name, ${language.name}', (tester) async {
        await tester.pumpFcApp(
          home: FcPage(title: 'Page', child: place),
          look: FcLook(language, size: const Size(393, 852), textScale: 3.1),
        );
        if (name == 'a question') {
          final answer = showFcConfirm(
            page,
            title: 'Let Molty do everything without asking?',
            confirm: 'Never ask',
          );
          await tester.pumpAndSettle();
          expect(tester.findObstacles(target: 0), isEmpty);
          await tester.tap(find.text('Never ask'));
          await tester.pumpAndSettle();
          expect(await answer, isTrue);
        }
        expect(tester.takeException(), isNull);
        expect(tester.findObstacles(target: 0), isEmpty);
      });
    }
  }

  testWidgets('the main action of a page says all of what it does', (
    tester,
  ) async {
    await tester.pumpFcApp(
      home: FcPage(
        title: 'Memory',
        primaryAction: FcBarItem(
          id: 'tell',
          icon: FcIcon.add,
          label: 'Tell it something',
          onPressed: () {},
        ),
        slivers: const [SliverToBoxAdapter()],
      ),
      look: const FcLook(
        DesignLanguage.material,
        size: Size(393, 852),
        textScale: 3.1,
      ),
    );
    expect(find.textContaining('Tell it'), findsOneWidget);
    expect(tester.findObstacles(target: 48), isEmpty);
  });
}
