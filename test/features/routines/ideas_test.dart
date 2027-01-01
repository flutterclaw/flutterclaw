import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

const _header = 'Start with an example';

void main() {
  String prompt(WidgetTester tester) => tester
      .widget<EditableText>(fieldNamed('What should it do?'))
      .controller
      .text;

  testWidgets('the list leads to ideas also when there are routines', (
    tester,
  ) async {
    final app = await showRoutines(tester);
    await tapOn(tester, rowNamed('More ideas'));
    expect(app.navigator.place.covers.single, isA<RoutineCover>());
    expect(find.text(_header), findsOneWidget);
  });

  testWidgets('an idea fills in the editor, until something else is written', (
    tester,
  ) async {
    final app = await showRoutines(tester, at: editorPlace());
    await tapOn(tester, rowNamed('Weekly review'));
    expect(prompt(tester), startsWith('Look back at my week'));
    expect(find.text(_header), findsNothing);
    expect(rowNamed('Friday'), findsNothing);

    // Another one, after the first was deleted.
    await typeInto(tester, 'What should it do?', '');
    await tapOn(tester, rowNamed('Tomorrow at a glance'));
    await tapOn(tester, buttonNamed('Add'));
    await tapOn(tester, buttonNamed('Add without'));
    final routine = bookOf(app).all.value.last;
    expect(routine.name, 'Tomorrow at a glance');
    expect((routine.timing as RunByCron).expression, '0 20 * * *');
  });

  testWidgets('one about a topic wants to know which', (tester) async {
    final app = await showRoutines(tester, at: editorPlace(), samples: false);
    await tapOn(tester, rowNamed('News about a topic'));
    await tapOn(tester, buttonNamed('Add'));
    expect(find.text('Write your topic at the end.'), findsOneWidget);
    expect(bookOf(app).all.value, isEmpty);
    await typeInto(
      tester,
      'What should it do?',
      '${prompt(tester)}electric bikes',
    );
    await tapOn(tester, buttonNamed('Add'));
    expect(bookOf(app).all.value.single.prompt, endsWith('electric bikes'));
  });

  testWidgets('one about a page begins with its address', (tester) async {
    final app = await showRoutines(tester, samples: false);
    await tapOn(tester, rowNamed('Watch a page or a price'));
    final address = tester
        .widgetList<FcFieldRow>(find.byType(FcFieldRow))
        .firstWhere((field) => field.autofocus);
    await typeInto(tester, address.label, 'https://example.com/price');
    await tapOn(tester, buttonNamed('Add'));
    final timing = bookOf(app).all.value.single.timing as RunOnEvent;
    expect(
      timing.trigger,
      isA<PageChanges>().having(
        (trigger) => trigger.url,
        'url',
        'https://example.com/price',
      ),
    );
  });

  testWidgets('one about email says that an account is missing, and leads '
      'there', (tester) async {
    final app = await showRoutines(tester, samples: false);
    expect(find.text('Needs an email account'), findsOneWidget);
    await tapOn(tester, rowNamed('Important email'));
    await tapOn(tester, rowNamed('Add an email account'));
    expect(app.navigator.place.covers.last.trail, [const EmailSpot()]);
    expect(app.navigator.place.covers, hasLength(2));
  });

  testWidgets('another machine cannot wait for something', (tester) async {
    await showRoutines(tester, at: editorPlace('studio'));
    expect(rowNamed('Morning briefing'), findsOneWidget);
    expect(rowNamed('Important email'), findsNothing);
    expect(rowNamed('Watch a page or a price'), findsNothing);
  });
}
