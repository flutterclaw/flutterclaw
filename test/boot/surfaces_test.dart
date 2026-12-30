import 'dart:ui' show Locale;

import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/surfaces/surface_maker.dart';
import 'package:flutterclaw/boot/surfaces/surfaces.dart';
import 'package:flutterclaw/host/notices/agent_faces.dart';
import 'package:flutterclaw/host/work/standby.dart' show Standby;
import 'package:flutterclaw/words/words.dart';

/// Counts what the system is asked to show.
final class CountingSystem implements NativeSystem {
  final system = FakeSystem();
  int widgets = 0;
  int shortcuts = 0;
  int directories = 0;

  @override
  Future<void> updateWidget(NativeWidgetState state) {
    widgets++;
    return system.updateWidget(state);
  }

  @override
  Future<void> setShortcuts(List<NativeShortcut> shortcuts) {
    this.shortcuts++;
    return system.setShortcuts(shortcuts);
  }

  @override
  Future<void> setDirectory(
    List<NativeAgentEntry> agents,
    List<NativeRoutineEntry> routines,
  ) {
    directories++;
    return system.setDirectory(agents, routines);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class HomeScreen {
  HomeScreen({List<FakeMachine>? machines, bool isAndroid = false})
    : fleet = FakeFleet(
        machines ??
            [
              phone(),
              FakeMachine(routines: [news]),
            ],
      ) {
    final faces = AgentFaces(preferences)..attach(fleet, LiveValue(const []));
    surfaces = Surfaces(
      native,
      fleet: fleet,
      maker: SurfaceMaker(
        fleet: fleet,
        preferences: preferences,
        faces: faces,
        showsContent: () => showsContent.value,
        canAnswer: () => canAnswer.value,
        words: () => lookupWords(const Locale('en')),
        now: () => DateTime.utc(2027, 1, 4, 20),
      ),
      setStandby: standbys.add,
      waiting: waiting,
      also: [showsContent, canAnswer, preferences.lastAgent],
      isAndroid: isAndroid,
    );
    addTearDown(surfaces.close);
  }

  static FakeMachine phone({List<Routine>? routines}) => FakeMachine(
    id: phoneMachineId,
    kind: MachineKind.phone,
    routines: routines,
    agents: [
      const AgentSummary(
        machineId: phoneMachineId,
        id: 'default',
        name: 'Vera',
        isDefault: true,
      ),
      if (routines != null)
        const AgentSummary(machineId: phoneMachineId, id: 'milo', name: 'Milo'),
    ],
  );

  static Routine planned(
    String name,
    DateTime at, {
    RoutineTiming timing = const RunByCron('30 7 * * *'),
    DateTime? last,
    bool isEnabled = true,
  }) => Routine(
    machineId: phoneMachineId,
    agentId: 'default',
    id: name,
    name: name,
    timing: timing,
    nextRunAt: at,
    lastRunAt: last,
    isEnabled: isEnabled,
  );

  static final news = Routine(
    machineId: 'studio',
    agentId: 'default',
    id: 'news',
    name: 'Morning news',
    timing: const RunEvery(Duration(hours: 1)),
    nextRunAt: DateTime.utc(2027, 1, 5, 8),
  );

  final native = CountingSystem();
  final preferences = Preferences.inMemory();
  final FakeFleet fleet;
  final waiting = LiveValue<List<Object>>(const []);
  final showsContent = LiveValue(true);
  final canAnswer = LiveValue(true);
  final List<Standby?> standbys = [];
  late final Surfaces surfaces;

  FakeSystem get system => native.system;
}

void main() {
  testWidgets('everything is there once it is known', (tester) async {
    final home = HomeScreen()..surfaces.start();
    await tester.pump(Surfaces.pause);
    final widget = home.system.widget!;
    expect(widget.title, 'Vera');
    expect(widget.waiting, 0);
    expect(widget.nextRoutine, 'Morning news');
    expect(
      widget.nextRoutineAtMillis,
      DateTime.utc(2027, 1, 5, 8).millisecondsSinceEpoch,
    );
    expect(widget.orbColors, hasLength(3));
    expect(
      [for (final entry in home.system.shortcuts) (entry.kind, entry.agentId)],
      [
        (NativeLaunchKind.chat, 'phone/default'),
        (NativeLaunchKind.chat, 'studio/default'),
        (NativeLaunchKind.talk, 'phone/default'),
      ],
    );
    expect(
      [for (final entry in home.system.agents) (entry.name, entry.subtitle)],
      [('Vera', 'This phone'), ('Molty', 'Studio Mac')],
    );
    expect(home.system.routines.single.id, 'studio/news');
  });

  testWidgets('changes come together, and only when there are any', (
    tester,
  ) async {
    final home = HomeScreen()..surfaces.start();
    await tester.pump(Surfaces.pause);
    home.waiting.value = [1];
    await tester.pump(const Duration(seconds: 1));
    home.waiting.value = [1, 2];
    await tester.pump(const Duration(seconds: 1));
    expect(home.native.widgets, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(home.native.widgets, 2);
    expect(home.system.widget!.waiting, 2);
    expect(home.system.widget!.line, '2 things are waiting for you');
    // The same as before.
    home.waiting.value = [3, 4];
    await tester.pump(Surfaces.pause);
    expect(home.native.widgets, 2);
    expect(home.native.shortcuts, 1);
    expect(home.native.directories, 1);
  });

  testWidgets('is up to date when the user leaves', (tester) async {
    final home = HomeScreen()
      ..surfaces.start()
      ..surfaces.isAttentive = true;
    await tester.pump(Surfaces.pause);
    home.waiting.value = [1];
    await tester.idle();
    home.surfaces.isAttentive = false;
    expect(home.native.widgets, 2);
    await tester.pump(Surfaces.pause);
    expect(home.native.widgets, 2);
  });

  testWidgets('a locked phone keeps what the user wants to keep', (
    tester,
  ) async {
    final home = HomeScreen()..showsContent.value = false;
    home.surfaces.start();
    await tester.pump(Surfaces.pause);
    expect(home.system.widget!.nextRoutine, isNull);
  });

  testWidgets('an app that has just started takes nothing away', (
    tester,
  ) async {
    final home = HomeScreen(machines: [])..surfaces.start();
    await tester.pump(Surfaces.pause);
    expect(home.native.widgets, 0);
    expect(home.native.shortcuts, 0);
    home.fleet.add(HomeScreen.phone());
    await tester.pump();
    await tester.pump(Surfaces.pause);
    expect(home.native.widgets, 1);
  });

  testWidgets('Android has no directory', (tester) async {
    final home = HomeScreen(isAndroid: true)..surfaces.start();
    await tester.pump(Surfaces.pause);
    expect(home.native.directories, 0);
  });

  group('who answers in the background', () {
    final briefing = HomeScreen.planned(
      'Morning briefing',
      DateTime.utc(2027, 1, 5, 7, 30),
      last: DateTime.utc(2027, 1, 4, 7, 30),
    );

    testWidgets('is the usual agent of this phone', (tester) async {
      final home = HomeScreen(
        machines: [
          HomeScreen.phone(routines: const []),
          FakeMachine(routines: [HomeScreen.news]),
        ],
      )..surfaces.start();
      await tester.pump(Surfaces.pause);
      expect(home.standbys.single?.name, 'Vera');
      // What another machine does is not up to this phone.
      expect(home.standbys.single?.next, isNull);
      home.preferences.lastAgent.value = 'phone/milo';
      await tester.pump(Surfaces.pause);
      expect(home.standbys.last?.name, 'Milo');
      expect(home.standbys.last?.agentId, 'phone/milo');
      // It has nothing to do with the background either.
      home.preferences.lastAgent.value = 'studio/default';
      await tester.pump(Surfaces.pause);
      expect(home.standbys.last?.name, 'Vera');
    });

    testWidgets('has the next routine that is worth it', (tester) async {
      final soon = DateTime.utc(2027, 1, 4, 20, 5);
      final home = HomeScreen(
        machines: [
          HomeScreen.phone(
            routines: [
              HomeScreen.planned('Late', DateTime.utc(2027, 1, 4, 19)),
              HomeScreen.planned('Off', soon, isEnabled: false),
              HomeScreen.planned(
                'Mail',
                soon,
                timing: const RunEvery(Duration(minutes: 15)),
              ),
              HomeScreen.planned(
                'Pulse',
                soon,
                timing: const RunByCron('*/10 * * * *'),
                last: DateTime.utc(2027, 1, 4, 19, 55),
              ),
              briefing,
              HomeScreen.planned('Holiday', DateTime.utc(2027, 3)),
            ],
          ),
        ],
      )..surfaces.start();
      await tester.pump(Surfaces.pause);
      expect(home.standbys.single?.next, (
        name: 'Morning briefing',
        at: DateTime.utc(2027, 1, 5, 7, 30),
      ));
    });

    testWidgets('keeps private what the user wants to keep', (tester) async {
      final home = HomeScreen(
        machines: [
          HomeScreen.phone(routines: [briefing]),
        ],
      )..showsContent.value = false;
      home.surfaces.start();
      await tester.pump(Surfaces.pause);
      expect(home.standbys.single?.next, isNull);
    });

    testWidgets('is told only when it changes', (tester) async {
      final home = HomeScreen()..surfaces.start();
      await tester.pump(Surfaces.pause);
      home.waiting.value = [1];
      await tester.pump(Surfaces.pause);
      expect(home.standbys, hasLength(1));
      home.canAnswer.value = false;
      await tester.pump(Surfaces.pause);
      expect(home.standbys, hasLength(2));
      expect(home.standbys.last?.canAnswer, isFalse);
    });
  });
}
