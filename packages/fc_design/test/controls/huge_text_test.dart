import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The largest text of iOS on a phone, where one word can need the whole line.
void main() {
  late BuildContext page;
  void act() {}
  Widget onPage(List<Widget> children) => SingleChildScrollView(
    padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: FcSpace.x4,
      children: children,
    ),
  );
  final places = <String, Widget>{
    'something that is not there': FcEmpty(
      icon: FcIcon.warning,
      title: 'Something went wrong.',
      action: 'Try again',
      onAction: act,
    ),
    'a request': onPage([
      FcApprovalCard(
        title: '“OpenClaw for iPad” wants to use your agents',
        preview: const FcTextPreview('Molty'),
        onAllow: act,
        onDeny: act,
      ),
    ]),
    'a question': Builder(
      builder: (context) {
        page = context;
        return const SizedBox.expand();
      },
    ),
    'buttons': onPage([
      FcButton(label: 'Choose what it may do', onPressed: act),
      FcButton(
        label: 'Choose what it may do',
        expand: true,
        size: FcButtonSize.large,
        onPressed: act,
      ),
    ]),
    'a reply': onPage([
      FcReply(
        agent: 'Molty',
        text: 'Here is the way.',
        time: '10:38 AM',
        showActions: true,
        actions: [
          FcAction(label: 'Aloud', icon: FcIcon.speaker, onSelected: act),
          FcAction(label: 'Again', icon: FcIcon.retry, onSelected: act),
          FcAction(label: 'Go on from here', onSelected: act),
        ],
      ),
    ]),
    'a menu': Center(
      child: FcMenu(
        actions: [
          FcAction(label: 'Camera', icon: FcIcon.camera, onSelected: act),
          FcAction(label: 'Commands', selected: true, onSelected: act),
        ],
        builder: (context, open) => FcButton(label: 'Add', onPressed: open),
      ),
    ),
    'files': onPage([
      const FcMarkdown(
        text: '![The castle above the old town](https://a.example/b.jpg)',
      ),
      FcAttachmentChip(
        attachment: const FcAttachment(id: 'a', name: 'Lease 2024.pdf'),
        onRemove: act,
      ),
    ]),
  };
  for (final (language, width) in [
    (DesignLanguage.glass, 393.0),
    (DesignLanguage.cupertino, 375.0),
    (DesignLanguage.material, 412.0),
    (DesignLanguage.material, 360.0),
  ]) {
    final look = FcLook(language, size: Size(width, 852), textScale: 3.1);
    for (final MapEntry(key: name, value: place) in places.entries) {
      testWidgets('nothing is torn or cut in $name, ${language.name} '
          '${width.round()}', (tester) async {
        await tester.pumpFcApp(
          home: FcPage(title: 'Page', child: place),
          look: look,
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
        if (name == 'a menu') {
          await tester.tap(find.text('Add'));
          await tester.pumpAndSettle();
          final entry = tester.getRect(find.text('Commands'));
          final check = find.byWidgetPredicate(
            (widget) => widget is FcIconView && widget.icon == FcIcon.check,
          );
          expect(
            tester.getRect(check).center.dy,
            inInclusiveRange(entry.top, entry.bottom),
          );
        }
        expect(tester.takeException(), isNull);
        expect(tester.findObstacles(target: 0), isEmpty);
      });
    }
  }

  for (final menu in [
    const <FcAction>[],
    [
      FcAction(label: 'Connect a machine', onSelected: act),
      FcAction(label: 'A new agent here', icon: FcIcon.add, onSelected: act),
    ],
  ]) {
    testWidgets('the main action of a page says all of what it does, '
        '${menu.length} choices', (tester) async {
      await tester.pumpFcApp(
        home: FcPage(
          title: 'Memory',
          primaryAction: FcBarItem(
            id: 'tell',
            icon: FcIcon.add,
            label: 'Tell it something',
            onPressed: menu.isEmpty ? act : null,
            menu: menu,
          ),
          slivers: const [SliverToBoxAdapter()],
        ),
        look: const FcLook(
          DesignLanguage.material,
          size: Size(412, 852),
          textScale: 3.1,
        ),
      );
      if (menu.isEmpty) {
        expect(find.textContaining('Tell it'), findsOneWidget);
      } else {
        await tester.tap(find.byTooltip('Tell it something'));
        await tester.pumpAndSettle();
        expect(find.text('Connect a machine'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      expect(tester.findObstacles(target: 48), isEmpty);
    });
  }
}
