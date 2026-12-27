import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';

/// The list of routines.
const listPlace = Place(destination: Destination.routines);

/// The page of one routine, opened from the list.
Place pagePlace(String machine, String id) => Place(
  destination: Destination.routines,
  trails: {
    Destination.routines: [RoutineSpot(machine, id)],
  },
);

/// The editor over the list, new without arguments.
Place editorPlace([String? machine, String? id]) => Place(
  destination: Destination.routines,
  covers: [RoutineCover(machineId: machine, routineId: id)],
);

/// The fake that holds the routines of a machine.
FakeRoutineBook bookOf(TestApp app, [String machine = 'phone']) =>
    app.fleet.find(machine)!.routines!;

/// What the fake holds for [id] now.
Routine routineOf(TestApp app, String id, [String machine = 'phone']) =>
    bookOf(app, machine).all.value.firstWhere((routine) => routine.id == id);

/// Shows [app], whose routines [prepare] can make slow or fail from the start.
Future<FakeRoutineBook> pumpWithBook(
  WidgetTester tester,
  TestApp app, {
  required Place at,
  void Function(FakeRoutineBook book)? prepare,
  bool settle = true,
}) async {
  final book = bookOf(app);
  prepare?.call(book);
  await app.pump(tester, at: at, settle: settle);
  return book;
}

/// The switch of the routine called [name].
Finder switchOf(String name) => find.byWidgetPredicate(
  (widget) => widget is FcSwitch && widget.label == '$name, on schedule',
);

Finder rowNamed(String title) => find.widgetWithText(FcRow, title);

/// The round button of the day called [name], such as Monday.
Finder dayNamed(String name) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == name,
);

/// Chooses how the routine in the editor repeats.
Future<void> repeat(WidgetTester tester, String kind) async {
  await tapOn(tester, rowNamed('Repeat'));
  await tapOn(tester, buttonNamed(kind));
}

/// The bar button or the button with this word.
Finder buttonNamed(String label) => find.text(label).hitTestable();

/// Scrolls to [finder], taps it and lets everything finish.
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

/// The text field with the label [label].
Finder fieldNamed(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        (widget is FcTextField && widget.label == label) ||
        (widget is FcFieldRow && widget.label == label),
  ),
  matching: find.byType(EditableText),
);

/// Writes [text] into the field with the label [label].
Future<void> typeInto(WidgetTester tester, String label, String text) async {
  await tester.ensureVisible(fieldNamed(label));
  await tester.pumpAndSettle();
  await tester.enterText(fieldNamed(label), text);
  await tester.pumpAndSettle();
}

/// Shows the app at [at] on a tall screen.
Future<TestApp> showRoutines(
  WidgetTester tester, {
  Place at = listPlace,
  bool samples = true,
  bool isAndroid = true,
  void Function(TestApp app)? prepare,
}) async {
  // High enough that lists build everything, as a test reads them.
  tester.view.physicalSize = const Size(1200, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final app = TestApp(isAndroid: isAndroid);
  if (samples) app.fillWithSamples();
  prepare?.call(app);
  await app.pump(
    tester,
    at: at,
    look: const FcLook(DesignLanguage.material, size: Size(400, 2000)),
  );
  return app;
}
