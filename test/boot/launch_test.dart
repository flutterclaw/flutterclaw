import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:fc_core/fc_core.dart' show newUuidHex;
import 'package:fc_native/fc_native.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/app_navigator.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/launch/agent_finder.dart';
import 'package:flutterclaw/boot/launch/kept_share.dart';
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
  Desk({bool isWelcomed = true, List<FakeMachine>? machines, Directory? on})
    : root = on ?? Directory.systemTemp.createTempSync('launch_'),
      fleet = FakeFleet(
        machines ??
            [
              FakeMachine(id: phoneMachineId, kind: MachineKind.phone),
              FakeMachine(),
            ],
      ) {
    preferences.isWelcomed.value = isWelcomed;
    addTearDown(() {
      desk.close();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
  }

  /// The disk of the phone.
  final Directory root;
  final preferences = Preferences.inMemory();
  final FakeFleet fleet;
  late final kept = KeptShare(Directory('${root.path}/kept'));
  final List<ShareNews> told = [];
  final phone = LiveValue<PhoneState>(const PhoneReady());

  /// Of the app. It is open unless a test puts another one here.
  Completer<void> door = Completer()..complete();
  final navigator = AppNavigator(
    home: (_) => const SizedBox(),
    buildCover: (_, _, _) => const SizedBox(),
  );

  /// Where a talk goes on in small.
  ChatRef? talking;
  late final desk = LaunchDesk(
    navigator: navigator,
    fleet: fleet,
    preferences: preferences,
    finder: AgentFinder(fleet: fleet, preferences: preferences, phone: phone),
    files: TemporaryFiles(base: () async => root),
    kept: kept,
    unlocked: () => door.future,
    chatToTalk: (agent) =>
        talking ??
        ChatRef.unborn(machineId: agent.machineId, agentId: agent.id),
    tell: told.add,
  );

  Place get place => navigator.place;

  /// Shares a file with three bytes and a text.
  NativeLaunch share({String text = 'Look', String? agentId}) {
    final file = File('${root.path}/${newUuidHex()}')
      ..writeAsBytesSync([1, 2, 3]);
    return launch(
      NativeLaunchKind.share,
      text: text,
      agentId: agentId,
      files: [
        NativeFile(
          path: file.path,
          name: 'cat.jpg',
          mimeType: 'image/jpeg',
          size: 3,
        ),
      ],
    );
  }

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

/// Work with real files takes a moment.
Future<void> until(bool Function() isSo) async {
  for (var i = 0; !isSo(); i++) {
    if (i == 400) fail('That never happened');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a link', () {
    test('leads to a page', () {
      final links = {
        'flutterclaw://inbox': Place.inbox,
        'flutterclaw:///agents': const Place(destination: Destination.agents),
        ' flutterclaw:///chats?over=settings/machines ': const Place(
          covers: [
            SettingsCover([MachinesSpot()]),
          ],
        ),
        'flutterclaw://': const Place(),
        // From the lock screen of an iPhone, see `OpenLink.home` of fc_native.
        'flutterclaw://chats': const Place(),
        'flutterclaw://server': const Place(destination: Destination.server),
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
        'flutterclaw://callback?runId=1&status=success',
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
    // One of them could not be read.
    expect(test.told, [ShareNews.incomplete]);
    expect(test.kept.isEmpty, isTrue);
  });

  group('what was shared without an agent', () {
    FakeMachine empty() =>
        FakeMachine(id: phoneMachineId, kind: MachineKind.phone, agents: []);
    const molty = AgentSummary(
      machineId: phoneMachineId,
      id: 'default',
      name: 'Molty',
    );

    test('waits until there is one, and nothing covers the app', () async {
      final machine = empty();
      final test = Desk(machines: [machine]);
      test.phone.value = const PhoneBroken('No space');
      final place = await test.open(test.share());
      expect(place.destination, Destination.agents);
      expect(test.told, [ShareNews.waits]);
      test.navigator.cover(const SettingsCover());
      test.phone.value = const PhoneReady();
      machine.agents.all.value = [molty];
      await pumpEventQueue();
      expect(test.place.destination, Destination.agents);
      test.navigator.uncover();
      await until(() => test.place.destination == Destination.chats);
      expect(test.draft.text, 'Look');
      expect(await test.draft.files.single.open().first, [1, 2, 3]);
      expect(test.kept.isEmpty, isTrue);
    });

    test('is there again after the app has ended', () async {
      final test = Desk(machines: [empty()]);
      test.phone.value = const PhoneStarting();
      test.desk
        ..take(test.share(text: 'One', agentId: 'studio/default'))
        ..take(test.share(text: 'Two', agentId: 'studio/default'));
      await until(() => !test.kept.isEmpty);
      // The process ends here, long before the agents have started.
      test.desk.close();
      await test.desk.settled;

      final next = Desk(on: test.root)..desk.start();
      await until(() => next.place != const Place());
      await next.desk.settled;
      expect(next.chat.machineId, 'studio');
      expect(next.draft.text, 'One\n\nTwo');
      expect(next.draft.files.map((file) => file.name), ['cat.jpg', 'cat.jpg']);
      expect(await next.draft.files.last.open().first, [1, 2, 3]);
      expect(next.told, isEmpty);

      final last = Desk(on: test.root)..desk.start();
      await pumpEventQueue();
      expect(last.place, const Place());
    });

    test('is on the disk while the app is locked', () async {
      final test = Desk()..door = Completer();
      test.desk.take(test.share());
      await until(() => !test.kept.isEmpty);
      test.desk.close();
      await test.desk.settled;
      expect(test.place, const Place());
      final next = Desk(on: test.root)..desk.start();
      await until(() => next.place != const Place());
      await next.desk.settled;
      expect(next.draft.files, hasLength(1));
    });

    test('is kept in memory when the disk is full', () async {
      final test = Desk(machines: [empty()]);
      // Nothing can be made below a file.
      File('${test.root.path}/kept').writeAsStringSync('');
      test.phone.value = const PhoneBroken('No space');
      await test.open(test.share());
      test.phone.value = const PhoneReady();
      test.fleet.machines.value.single.agents.all.value = [molty];
      await until(() => test.place.destination == Destination.chats);
      expect(await test.draft.files.single.open().first, [1, 2, 3]);
    });
  });

  test('a lost picture goes to its chat, and leaves what is there', () async {
    final test = Desk();
    const chat = ChatRef(machineId: 'studio', agentId: 'default', chatId: 'c');
    test.fleet.find('studio')!.openChat('default', 'c')
      ..saveDraft(const ChatMessage(text: 'Look at'))
      ..close();
    test.desk.giveBack(chat, const [
      FakeFile(id: 'p', name: 'a.jpg', mimeType: 'image/jpeg'),
    ]);
    await test.desk.settled;
    expect(test.chat, chat);
    expect(test.draft.text, 'Look at');
    expect(test.draft.files.single.name, 'a.jpg');
    // The machine was removed.
    test.desk.giveBack(
      const ChatRef(machineId: 'gone', agentId: 'a', chatId: 'c'),
      const [],
    );
    await test.desk.settled;
    expect(test.chat, chat);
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
    final talk = test.place.covers.single as TalkCover;
    expect(talk.chat.machineId, 'studio');
    // Whoever talks already goes on.
    await test.open(launch(NativeLaunchKind.talk));
    expect(test.place.covers, [talk]);
    await test.open(launch(NativeLaunchKind.talk, agentId: 'phone/default'));
    expect((test.place.covers.single as TalkCover).chat.machineId, 'phone');
    // Also when its page was made small.
    test.navigator.uncover();
    test.talking = const ChatRef(
      machineId: 'phone',
      agentId: 'default',
      chatId: 'goes on',
    );
    await test.open(launch(NativeLaunchKind.talk, agentId: 'phone/default'));
    expect(test.place.covers, [TalkCover(test.talking!)]);
    await test.open(launch(NativeLaunchKind.routine, targetId: 'studio/r1'));
    expect(test.place.covers, isEmpty);
    expect(test.place.trailOf(Destination.routines), [
      const RoutineSpot('studio', 'r1'),
    ]);
    await test.open(launch(NativeLaunchKind.inbox));
    expect(test.place.destination, Destination.chats);
    expect(test.place.trailOf(Destination.chats), const [InboxSpot()]);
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
    expect(test.place, Place.inbox);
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
