import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/app_navigator.dart';

/// A page with a button for each of the four things a page can do.
class _Plain extends StatefulWidget {
  const _Plain(this.name);

  final String name;

  @override
  State<_Plain> createState() => _PlainState();
}

class _PlainState extends State<_Plain> {
  static int made = 0;

  @override
  void initState() {
    super.initState();
    made++;
  }

  @override
  Widget build(BuildContext context) => FcPage(
    title: widget.name,
    slivers: [
      SliverList.list(
        children: [
          for (final (label, act) in <(String, VoidCallback)>[
            ('open', () => context.open(const AboutSpot())),
            ('cover', () => context.cover(const AddMachineCover())),
            ('leave', context.leave),
            (
              'sheet',
              () => showFcSheet<void>(
                context,
                builder: (_) => Builder(
                  builder: (context) => FcButton(
                    label: 'from sheet',
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.open(const HelpSpot());
                    },
                  ),
                ),
              ),
            ),
          ])
            FcButton(label: '${widget.name} $label', onPressed: act),
        ],
      ),
    ],
  );
}

AppNavigator _navigator([Place place = const Place()]) {
  late final AppNavigator navigator;
  Widget panes(List<Spot> trail, Standing Function(int depth) at) => FcPanes(
    list: StandingScope(standing: at(0), child: const _Plain('list')),
    empty: const SizedBox.shrink(),
    details: [
      for (final (index, spot) in trail.indexed)
        StandingScope(
          key: navigator.keyOf(spot),
          standing: at(index + 1),
          child: _Plain(spot.name),
        ),
    ],
    onBack: () => navigator.place = navigator.place.closed(at(trail.length)),
  );
  return navigator = AppNavigator(
    place: place,
    home: (context) => panes(
      AppNavigator.watch(context).place.trailOf(Destination.chats),
      (depth) => Standing.inDestination(Destination.chats, depth),
    ),
    buildCover: (context, cover, index) => cover is SettingsCover
        ? panes(cover.trail, (depth) => Standing.inCover(index, depth))
        : _Plain(cover.name),
  );
}

Future<void> _pump(WidgetTester tester, AppNavigator navigator) =>
    tester.pumpFcApp(
      look: const FcLook(DesignLanguage.material),
      router: RouterConfig(
        routerDelegate: navigator,
        backButtonDispatcher: RootBackButtonDispatcher(),
      ),
    );

void main() {
  testWidgets('pages open and leave where they stand', (tester) async {
    final navigator = _navigator();
    await _pump(tester, navigator);
    await tester.tap(find.text('list open'));
    await tester.pumpAndSettle();
    expect(navigator.place.trailOf(Destination.chats), [const AboutSpot()]);

    await tester.tap(find.text('about leave'));
    await tester.pumpAndSettle();
    expect(navigator.place, const Place(trails: {Destination.chats: []}));
    expect(find.text('list open').hitTestable(), findsOneWidget);
  });

  testWidgets('a cover lies above, and back closes it', (tester) async {
    final navigator = _navigator();
    await _pump(tester, navigator);
    await tester.tap(find.text('list cover'));
    await tester.pumpAndSettle();
    expect(navigator.place.covers, [const AddMachineCover()]);
    expect(find.text('list open').hitTestable(), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(navigator.place.covers, isEmpty);

    // The page can also go by itself.
    navigator.cover(const AddMachineCover());
    await tester.pumpAndSettle();
    await tester.tap(find.text('add-machine leave'));
    await tester.pumpAndSettle();
    expect(navigator.place.covers, isEmpty);
    expect(find.text('list open').hitTestable(), findsOneWidget);
  });

  testWidgets('back goes through the pages of a cover first', (tester) async {
    final navigator = _navigator(
      const Place(
        covers: [
          SettingsCover([AboutSpot(), HelpSpot()]),
        ],
      ),
    );
    await _pump(tester, navigator);
    expect(find.text('help open').hitTestable(), findsOneWidget);
    for (final expected in [
      const [
        SettingsCover([AboutSpot()]),
      ],
      const [SettingsCover()],
      const <Cover>[],
    ]) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(navigator.place.covers, expected);
    }
  });

  testWidgets('what a sheet opens lies above the page below', (tester) async {
    final navigator = _navigator(
      const Place(
        trails: {
          Destination.chats: [AboutSpot()],
        },
      ),
    );
    await _pump(tester, navigator);
    await tester.tap(find.text('about sheet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('from sheet'));
    await tester.pumpAndSettle();
    expect(navigator.place.trailOf(Destination.chats), [
      const AboutSpot(),
      const HelpSpot(),
    ]);
  });

  testWidgets('nothing lies above what a notification leads to', (
    tester,
  ) async {
    final navigator = _navigator();
    await _pump(tester, navigator);
    // A sheet below a cover, and one above it.
    await tester.tap(find.text('list sheet'));
    await tester.pumpAndSettle();
    navigator.cover(const SettingsCover());
    await tester.pumpAndSettle();
    await tester.tap(find.text('list sheet').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('from sheet').hitTestable(), findsOneWidget);

    navigator.go(Destination.chats, [const AboutSpot()]);
    await tester.pumpAndSettle();
    expect(find.text('from sheet', skipOffstage: false), findsNothing);
    expect(find.text('about open').hitTestable(), findsOneWidget);
    expect(navigator.place.covers, isEmpty);

    navigator.show(
      const Place(
        trails: {
          Destination.chats: [HelpSpot()],
        },
        covers: [
          SettingsCover([AboutSpot()]),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('about open').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('help open').hitTestable(), findsOneWidget);
  });

  testWidgets('a page that gets another name is not built again', (
    tester,
  ) async {
    final navigator = _navigator(
      const Place(
        trails: {
          Destination.chats: [AboutSpot()],
        },
      ),
    );
    await _pump(tester, navigator);
    final made = _PlainState.made;
    navigator.rename(const AboutSpot(), const HelpSpot());
    await tester.pumpAndSettle();
    expect(find.text('help open'), findsOneWidget);
    expect(_PlainState.made, made);
    navigator.rename(const HelpSpot(), const LogSpot());
    await tester.pumpAndSettle();
    expect(_PlainState.made, made);
    await tester.tap(find.text('log leave'));
    await tester.pumpAndSettle();
    expect(navigator.place.trailOf(Destination.chats), isEmpty);
  });

  test('what stands in for a choice gives way to one', () {
    final navigator = _navigator();
    const list = Standing.inDestination(Destination.agents, 0);
    navigator.standIn(const AboutSpot(), from: list);
    expect(navigator.place.trailOf(Destination.agents), [const AboutSpot()]);
    expect(navigator.chosenPlace.trailOf(Destination.agents), isEmpty);

    // Something is there already.
    navigator.standIn(const HelpSpot(), from: list);
    expect(navigator.place.trailOf(Destination.agents), [const AboutSpot()]);

    // A page opened from it was asked for, and it leads there.
    navigator.place = navigator.place.opened(
      const LogSpot(),
      from: const Standing.inDestination(Destination.agents, 1),
    );
    expect(navigator.chosenPlace, navigator.place);

    // The same page is a choice once the user has opened it.
    navigator.place = const Place();
    navigator.standIn(const AboutSpot(), from: list);
    navigator.go(Destination.agents, [const AboutSpot()]);
    expect(navigator.chosenPlace, navigator.place);

    // And once they have begun something in it.
    navigator.place = const Place();
    navigator.standIn(const AboutSpot(), from: list);
    navigator.keep(const HelpSpot());
    expect(navigator.chosenPlace, const Place());
    navigator.keep(const AboutSpot());
    expect(navigator.chosenPlace, navigator.place);
    navigator.dispose();
  });
}
