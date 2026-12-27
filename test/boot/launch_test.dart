import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:fc_native/fc_native.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/app_navigator.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/launch/agent_finder.dart';
import 'package:flutterclaw/boot/launch/launch_desk.dart';
import 'package:flutterclaw/boot/launch/link_reader.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/local/this_phone.dart';

NativeLaunch launch(
  NativeLaunchKind kind, {
  String? uri,
  String? text,
  String? agentId,
  String? targetId,
  List<NativeFile> files = const [],
}) => NativeLaunch(
  kind: kind,
  uri: uri,
  text: text,
  agentId: agentId,
  targetId: targetId,
  files: files,
);

final class Desk {
  Desk({bool isWelcomed = true, List<FakeMachine>? machines})
    : fleet = FakeFleet(
        machines ??
            [
              FakeMachine(id: phoneMachineId, kind: MachineKind.phone),
              FakeMachine(),
            ],
      ) {
    preferences.isWelcomed.value = isWelcomed;
    addTearDown(() {
      desk.close();
      root.deleteSync(recursive: true);
    });
  }

  final root = Directory.systemTemp.createTempSync('launch_');
  final preferences = Preferences.inMemory();
  final FakeFleet fleet;
  final phone = LiveValue<PhoneState>(const PhoneReady());

  /// Of the app. It is open unless a test puts another one here.
  Completer<void> door = Completer()..complete();
  final navigator = AppNavigator(
    home: (_) => const SizedBox(),
    buildCover: (_, _, _) => const SizedBox(),
  );
  late final desk = LaunchDesk(
    navigator: navigator,
    fleet: fleet,
    preferences: preferences,
    finder: AgentFinder(fleet: fleet, preferences: preferences, phone: phone),
    files: TemporaryFiles(base: () async => root),
    unlocked: () => door.future,
  );

  Place get place => navigator.place;

  Future<Place> open(NativeLaunch launch) async {
    desk.take(launch);
    await desk.settled;
    return place;
  }

  /// The chat that is open, and what is in its composer.
  ChatRef get chat =>
      (place.trailOf(Destination.chats).single as ChatSpot).chat;
  ChatMessage get draft {
    final handle = fleet
        .find(chat.machineId)!
        .openChat(chat.agentId, chat.chatId);
    addTearDown(handle.close);
    return handle.draft.value;
  }
}

void main() {
  group('a link', () {
    test('leads to a page', () {
      final links = {
        'flutterclaw://inbox': const Place(destination: Destination.inbox),
        'flutterclaw:///agents': const Place(destination: Destination.agents),
        ' flutterclaw:///chats?over=settings/machines ': const Place(
          covers: [
            SettingsCover([MachinesSpot()]),
          ],
        ),
        'flutterclaw://': const Place(),
      };
      for (final MapEntry(key: link, value: place) in links.entries) {
        expect(
          readLink(link),
          isA<PlaceGoal>().having((goal) => goal.place, link, place),
        );
      }
    });

    test('does nothing there', () {
      for (final cover in [
        'talk,phone,default,1',
        'add-machine,http:%2F%2Fevil.example',
        'sign-in-again,studio',
        'welcome',
      ]) {
        final goal = readLink('flutterclaw:///chats?over=$cover') as PlaceGoal;
        expect(goal.place.covers, isEmpty, reason: cover);
      }
    });

    test('with a code fills in the page that connects', () {
      for (final (link, input) in [
        ('oc-pair://abc', 'oc-pair://abc'),
        (
          'flutterclaw://connect?to=http%3A%2F%2F10.0.0.2%3A9119',
          'http://10.0.0.2:9119',
        ),
        ('flutterclaw://pair?code=abc', 'abc'),
      ]) {
        expect(
          readLink(link),
          isA<MachineGoal>().having((goal) => goal.input, link, input),
        );
      }
    });

    test('of somebody else, or none at all, is no goal', () {
      for (final link in [
        '',
        'https://example.com/chats',
        'flutterclaw://shortcut-result/1/success',
        'flutterclaw://connect',
        'flutterclaw://connect?to=%FF',
        'flutterclaw://chats?over=${'a' * 9000}',
        'flutterclaw://[',
        'flutterclaw:///chats?over=%FF',
      ]) {
        expect(readLink(link), isA<NoGoal>(), reason: link);
      }
    });
  });

  test('what was shared is in the composer, and was not sent', () async {
    final test = Desk();
    final shared = File('${test.root.path}/shared.jpg')
      ..writeAsBytesSync([1, 2, 3]);
    await test.open(
      launch(
        NativeLaunchKind.share,
        text: ' Look at this ',
        uri: 'https://example.com',
        agentId: 'studio/default',
        files: [
          NativeFile(
            path: shared.path,
            name: 'cat.jpg',
            mimeType: 'image/jpeg',
            size: 3,
          ),
          NativeFile(
            path: '${test.root.path}/gone',
            name: 'gone',
            mimeType: 'text/plain',
            size: 1,
          ),
        ],
      ),
    );
    expect(test.chat.machineId, 'studio');
    expect(test.draft.text, 'Look at this\n\nhttps://example.com');
    expect(test.draft.files.single.name, 'cat.jpg');
    expect(await test.draft.files.single.open().first, [1, 2, 3]);
    expect(shared.existsSync(), isFalse);
    for (final chat in test.fleet.machines.value.last.allChats) {
      expect(chat.sent, isEmpty);
    }
  });

  test('a shared code connects a machine', () async {
    final test = Desk();
    final place = await test.open(
      launch(NativeLaunchKind.share, text: 'oc-pair://abc'),
    );
    expect(place.covers, [const AddMachineCover('oc-pair://abc')]);
  });

  test('the home screen leads to chats, routines and the inbox', () async {
    final test = Desk();
    await test.open(launch(NativeLaunchKind.ask, agentId: 'studio/default'));
    expect(test.chat.isUnborn, isTrue);
    expect(test.preferences.lastAgent.value, 'studio/default');
    await test.open(
      launch(NativeLaunchKind.chat, targetId: 'studio/default/a/b'),
    );
    expect(test.chat.chatId, 'a/b');
    // Without a name it is the agent from before.
    await test.open(launch(NativeLaunchKind.talk));
    expect((test.place.covers.single as TalkCover).chat.machineId, 'studio');
    await test.open(launch(NativeLaunchKind.routine, targetId: 'studio/r1'));
    expect(test.place.covers, isEmpty);
    expect(test.place.trailOf(Destination.routines), [
      const RoutineSpot('studio', 'r1'),
    ]);
    await test.open(launch(NativeLaunchKind.inbox));
    expect(test.place.destination, Destination.inbox);
  });

  test('nothing covers the first start', () async {
    final test = Desk(isWelcomed: false);
    test.desk.take(launch(NativeLaunchKind.link, uri: 'oc-pair://abc'));
    await pumpEventQueue();
    expect(test.place, const Place());
    test.preferences.isWelcomed.value = true;
    await test.desk.settled;
    expect(test.place.covers, [const AddMachineCover('oc-pair://abc')]);
  });

  test('waits in front of the locked app, and is not lost', () async {
    final test = Desk()..door = Completer();
    test.desk
      ..take(launch(NativeLaunchKind.ask, text: 'Hello'))
      ..take(launch(NativeLaunchKind.inbox));
    await pumpEventQueue();
    expect(test.place, const Place());
    test.door.complete();
    await test.desk.settled;
    expect(test.place.destination, Destination.inbox);
    expect(test.place.trailOf(Destination.chats), hasLength(1));
  });

  test('a locked app that ends does not wait for ever', () async {
    final test = Desk()..door = Completer();
    test.desk
      ..take(launch(NativeLaunchKind.inbox))
      ..close();
    await test.desk.settled;
    expect(test.place, const Place());
  });

  test('waits for the agents of this phone', () async {
    final machine = FakeMachine(
      id: phoneMachineId,
      kind: MachineKind.phone,
      agents: [],
    );
    final test = Desk(machines: [machine]);
    test.phone.value = const PhoneStarting();
    test.desk.take(launch(NativeLaunchKind.ask, text: 'Hello'));
    await pumpEventQueue();
    expect(test.place, const Place());
    test.phone.value = const PhoneReady();
    await pumpEventQueue();
    expect(test.place, const Place());
    machine.agents.all.value = [
      const AgentSummary(
        machineId: phoneMachineId,
        id: 'default',
        name: 'Molty',
      ),
    ];
    await test.desk.settled;
    expect(test.draft.text, 'Hello');
  });

  test('without any agent it leads to where one is made', () async {
    final test = Desk(machines: []);
    test.phone.value = const PhoneBroken('No space');
    final place = await test.open(launch(NativeLaunchKind.ask));
    expect(place.destination, Destination.agents);
  });

  test('a wish that nobody can fulfil any more ends', () async {
    final test = Desk(isWelcomed: false);
    test.desk
      ..take(launch(NativeLaunchKind.inbox))
      ..close();
    await test.desk.settled;
    expect(test.place, const Place());
  });
}
