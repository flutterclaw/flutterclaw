import 'dart:io';

import 'package:fc_native/fc_native.dart' hide MediaKey, PostedNotice;
import 'package:fc_native/fc_native.dart' as native show PostedNotice;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart'
    show MethodCall, PlatformException, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/everyday/apps.dart';
import 'package:flutterclaw/device/everyday/clipboard.dart';
import 'package:flutterclaw/device/everyday/doors.dart';
import 'package:flutterclaw/device/everyday/messages.dart';
import 'package:flutterclaw/device/everyday/opening_reach.dart';
import 'package:flutterclaw/device/everyday/posted_notices.dart';
import 'package:flutterclaw/device/everyday/readings.dart';
import 'package:flutterclaw/device/outside/file_picking.dart';
import 'package:flutterclaw/device/outside/share_sheet.dart';
import 'package:flutterclaw/host/notices/notice_load.dart';

Matcher throwsObstacle(Obstacle obstacle) => throwsA(
  isA<PhoneUnavailable>().having((e) => e.obstacle, 'obstacle', obstacle),
);

final class _Pickers implements SystemPickers {
  List<ChosenFile> chosen = [];
  String? error;

  @override
  Future<List<ChosenFile>> files({required bool several}) async {
    if (error case final code?) throw PlatformException(code: code);
    return chosen;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _FullSystem implements NativeSystem {
  NativeException? error;

  @override
  Future<NativeStatus> status() => FakeSystem().status();

  @override
  Future<NativeResources> resources() async {
    if (error case final error?) throw error;
    return NativeResources(
      totalMemory: 8000,
      availableMemory: 2000,
      totalStorage: 100000,
      freeStorage: 40000,
      uptimeSeconds: 3600,
      isMemoryLow: true,
      lowMemoryLimit: 500,
      isDozing: true,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Its switch is on, and the service is not there.
final class _Unconnected implements NativePosted {
  @override
  Future<PostedAccess> access() async => PostedAccess.on;

  @override
  Future<List<native.PostedNotice>> list() async =>
      throw const NativeException(NativeErrorCode.off, '');

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late FakeNative fake;
  late bool isOnScreen;
  late List<Uri> opened;

  setUp(() {
    fake = FakeNative();
    isOnScreen = true;
    opened = [];
  });

  Future<bool> open(Uri address) async {
    opened.add(address);
    return address.scheme != 'nobody';
  }

  test('notifications of other apps, the newest first', () async {
    native.PostedNotice posted(String key, int at, {String app = 'Mail'}) =>
        native.PostedNotice(
          key: key,
          packageName: 'com.example.mail',
          appName: app,
          title: 'T',
          postedMillis: at,
          isOngoing: false,
          canDismiss: true,
          canReply: false,
        );
    fake.posted.notices.addAll([posted('a', 1), posted('b', 2, app: '')]);
    final [first, second] = await PhonePostedNotices(fake.posted).list();
    expect((first.key, first.app), ('b', 'com.example.mail'));
    expect((second.app, second.postedAt.millisecondsSinceEpoch), ('Mail', 1));
  });

  test('Android has not connected what the user switched on', () async {
    final notices = PhonePostedNotices(_Unconnected());
    await expectLater(
      notices.list(),
      throwsA(
        isA<PhoneUnavailable>().having(
          (it) => it.message,
          'message',
          contains('off and on again'),
        ),
      ),
    );
  });

  group('Messages', () {
    late PhoneMessages messages;
    setUp(
      () => messages = PhoneMessages(
        fake.device,
        isOnScreen: () => isOnScreen,
        open: open,
      ),
    );

    test('reach only whom they name', () async {
      await messages.writeText(['+49 (30) 123-45'], 'Hi');
      expect(fake.device.messages.single.recipients, ['+493012345']);
      await messages.call('*100#');
      expect(fake.device.dialed, ['*100#']);
      for (final number in ['1234;5678', 'Ann', '12,34', '']) {
        await expectLater(
          messages.writeText([number], 'Hi'),
          throwsA(isA<PhoneFailed>()),
        );
      }
    });

    test('an e-mail', () async {
      await messages.writeEmail(
        to: ['a+b@example.com', 'c@example.com'],
        subject: 'A & B?',
        body: 'Line\nbcc=x@example.com',
      );
      expect(
        '${opened.single}',
        'mailto:a%2Bb%40example.com,c%40example.com?subject=A%20%26%20B%3F'
            '&body=Line%0D%0Abcc%3Dx%40example.com',
      );
      await expectLater(
        messages.writeEmail(to: ['a@example.com?bcc=x@example.com']),
        throwsA(isA<PhoneFailed>()),
      );
    });

    test('need the screen', () async {
      isOnScreen = false;
      await expectLater(
        messages.call('123'),
        throwsObstacle(Obstacle.needsScreen),
      );
      await expectLater(
        messages.writeEmail(to: ['a@example.com']),
        throwsObstacle(Obstacle.needsScreen),
      );
    });
  });

  test('the clipboard', () async {
    final calls = <MethodCall>[];
    var text = 'Hello';
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return call.method == 'Clipboard.getData' ? {'text': text} : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final clipboard = PhoneClipboard(isOnScreen: () => isOnScreen);
    expect(await clipboard.read(), 'Hello');
    text = '';
    expect(await clipboard.read(), isNull);
    isOnScreen = false;
    await expectLater(clipboard.read(), throwsObstacle(Obstacle.needsScreen));
    await clipboard.write('x');
    expect(calls.last.arguments, {'text': 'x'});
  });

  test('apps by name', () async {
    ScreenApp app(
      String id,
      String name, {
      bool isProtected = false,
      bool isBrowser = false,
      bool isMessenger = false,
      bool isSystem = false,
      bool hasIcon = true,
      ScreenCare? care,
    }) => ScreenApp(
      packageName: id,
      name: name,
      isProtected: isProtected,
      isBrowser: isBrowser,
      isMessenger: isMessenger,
      isSystem: isSystem,
      hasIcon: hasIcon,
      care: care,
    );
    fake.screen.installed = [
      app('b', 'zoo', isProtected: true),
      app(
        'a',
        'Ant',
        isBrowser: true,
        isMessenger: true,
        care: ScreenCare.money,
      ),
      app('c', 'keys', isSystem: true, hasIcon: false),
    ];
    final apps = await PhoneApps(fake.screen, fake.intents).list();
    expect([for (final app in apps) app.name], ['Ant', 'zoo']);
    expect([for (final app in apps) app.isProtected], [false, true]);
    expect([for (final app in apps) app.care], [AppCare.money, null]);
    expect([for (final app in apps) app.isBrowser], [true, false]);
    expect([for (final app in apps) app.isMessenger], [true, false]);
    final all = await PhoneApps(fake.screen, fake.intents).list(isAll: true);
    expect([for (final app in all) app.name], ['Ant', 'keys', 'zoo']);
    expect([for (final app in all) app.isSystem], [false, true, false]);
    expect([for (final app in all) app.hasIcon], [true, false, true]);
  });

  test('an app does not open while the user has the phone', () async {
    await fake.screen.showControlBar(
      agentName: 'Ada',
      step: '',
      labels: ScreenBarLabels(stop: '', goOn: '', paused: '', asking: ''),
    );
    fake.screen.pause();
    await expectLater(
      PhoneApps(fake.screen, fake.intents).open('com.example.mail'),
      throwsA(isA<ScreenPaused>()),
    );
    expect(fake.screen.actions, isEmpty);
  });

  test('an app opens without control of the screen', () async {
    final apps = PhoneApps(fake.screen, fake.intents);
    expect(apps.opensAlone, isTrue);
    await apps.open('com.example.mail');
    expect(fake.screen.actions, ['openApp com.example.mail']);
    fake.screen.isAppOnScreen = false;
    await expectLater(
      apps.open('com.example.mail'),
      throwsObstacle(Obstacle.needsScreen),
    );
  });

  group('Pages of other apps', () {
    const intent = AppIntent(
      action: 'android.intent.action.SEND',
      type: 'text/plain',
      appId: 'com.example.maps',
      extras: {'n': 1},
    );

    test('are started as they were asked for', () async {
      final pages = PhoneApps(fake.screen, fake.intents).pages;
      final target = await pages.targetOf(intent);
      expect(
        (target!.id, target.name, target.isChoice),
        ('com.example.maps', 'Maps', false),
      );
      await pages.start(intent, target: target);
      final started = fake.intents.started.single;
      expect(started.action, intent.action);
      expect(started.type, 'text/plain');
      expect(started.packageName, 'com.example.maps');
      expect(started.extras, {'n': 1});

      fake.intents.isAppOnScreen = false;
      await expectLater(
        pages.start(intent, target: target),
        throwsObstacle(Obstacle.needsScreen),
      );
      fake.intents.target = null;
      expect(await pages.targetOf(intent), isNull);
    });

    test('are listed, or there is no such app', () async {
      final pages = PhoneApps(fake.screen, fake.intents).pages;
      fake.intents.declared['com.example.maps'] = [
        IntentPage(
          name: 'com.example.maps.Search',
          label: 'Search',
          actions: ['a.b.C'],
          addresses: ['geo:'],
          types: [],
        ),
      ];
      final page = (await pages.of('com.example.maps'))!.single;
      expect(page.name, 'com.example.maps.Search');
      expect(page.addresses, ['geo:']);
      expect(await pages.of('com.gone'), isNull);
    });
  });

  group('Doors', () {
    late Directory directory;
    late _Pickers pickers;
    late List<List<String>> shared;
    late List<String?> subjects;
    late bool showsContent;
    late OpeningReach reach;
    NoticeAgent? agent;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('fc_doors_');
      pickers = _Pickers();
      shared = [];
      subjects = [];
      showsContent = true;
      reach = OpeningReach(
        fake.screen,
        isOnScreen: () => isOnScreen,
        onChange: () {},
      );
      agent = NoticeAgent(id: 'k', name: 'Kay', color: 1);
      addTearDown(() => directory.deleteSync(recursive: true));
    });

    PhoneDoors doors({bool isAndroid = true}) {
      final files = TemporaryFiles(base: () async => directory);
      return PhoneDoors(
        fake.native,
        files: files,
        sheet: ShareSheet(
          files: files,
          show: ({text, subject, paths = const [], from}) async {
            shared.add(paths);
            subjects.add(subject);
            return text != 'no';
          },
        ),
        pickers: pickers,
        isAndroid: isAndroid,
        reach: reach,
        showsContent: () => showsContent,
        agentOf: (name) => agent,
        hiddenText: (name) => 'News from $name',
        open: open,
      );
    }

    test('open what an app may open', () async {
      await doors().open(Uri.parse('https://example.com'));
      await doors().open(Uri.parse('spotify:track:1'));
      await expectLater(
        doors().open(Uri.parse('nobody:x')),
        throwsObstacle(Obstacle.unsupported),
      );
      for (final address in [
        'FlutterClaw://pair?x=1',
        'intent://x#Intent;end',
        'file:///etc/hosts',
        'content://sms',
        'javascript:alert(1)',
        'oc-pair://abc',
        'example.com',
      ]) {
        await expectLater(
          doors().open(Uri.parse(address)),
          throwsA(isA<PhoneFailed>()),
        );
      }
      expect(opened, hasLength(3));
      isOnScreen = false;
      await expectLater(
        doors().open(Uri.parse('https://example.com')),
        throwsObstacle(Obstacle.needsScreen),
      );
    });

    test('open from behind what the user has allowed', () async {
      isOnScreen = false;
      await reach.refresh();
      expect(doors().opensFromAnywhere, isFalse);
      fake.screen.isAppOnScreen = false;
      fake.screen.isAboveOthers = true;
      await reach.refresh();
      expect(doors().opensFromAnywhere, isTrue);
      // The plugin needs a window, which the app may not have now.
      await doors().open(Uri.parse('https://example.com'));
      expect(opened, isEmpty);
      expect(fake.screen.actions, ['openAddress https://example.com']);
      await doors().openSettings(SettingsPage.aboveOthers);
      await expectLater(
        doors().share(text: 'x'),
        throwsObstacle(Obstacle.needsScreen),
      );
    });

    test('share copies, and no links', () async {
      final path = '${directory.path}/a.txt';
      File(path).writeAsStringSync('x');
      expect(await doors().share(paths: [path]), isTrue);
      expect(shared.single.single, isNot(path));
      expect(File(shared.single.single).readAsStringSync(), 'x');
      await doors().share(text: 'x', subject: 'Greetings');
      expect(subjects.last, 'Greetings');
      Link('${directory.path}/link').createSync(path);
      await expectLater(
        doors().share(paths: ['${directory.path}/link']),
        throwsA(isA<PhoneFailed>()),
      );
      expect(await doors().share(text: 'no'), isFalse);
      await expectLater(doors().share(), throwsA(isA<PhoneFailed>()));
    });

    test('let the user choose files', () async {
      final path = '${directory.path}/b.csv';
      File(path).writeAsStringSync('x');
      pickers.chosen = [ChosenFile(path: path, name: 'b.csv')];
      final file = (await doors().pickFiles()).single;
      expect((file.name, file.mimeType), ('b.csv', 'text/csv'));
      expect(File(file.path).existsSync(), isTrue);
      pickers.error = 'already_active';
      await expectLater(doors().pickFiles(), throwsObstacle(Obstacle.busy));
    });

    test('a notice names the agent', () async {
      final door = doors();
      await door.notify(askedBy: 'Kay', title: 'Bank', body: 'Pay');
      final notice = fake.notices.shown.values.single;
      expect(
        (notice.agent?.name, notice.title, notice.body),
        ('Kay', 'Bank', 'Pay'),
      );
      agent = null;
      await door.notify(askedBy: 'Kay', title: 'Bank', body: 'Pay');
      expect(fake.notices.shown.values.last.title, 'Kay: Bank');
      showsContent = false;
      await door.notify(askedBy: 'Kay', title: 'Bank', body: 'Pay');
      final hidden = fake.notices.shown.values.last;
      expect((hidden.title, hidden.body), ('Kay', 'News from Kay'));
      for (var i = 0; i < 30; i++) {
        await door.notify(askedBy: 'Kay', title: '$i', body: '');
      }
      expect(fake.notices.shown, hasLength(8));
      fake.notices.allowed = NoticePermission.denied;
      await expectLater(
        door.notify(askedBy: 'Kay', title: 'x', body: ''),
        throwsObstacle(Obstacle.notAllowed),
      );
    });

    test('a notice makes no sound while the app is on the screen', () async {
      final door = doors();
      await door.notify(askedBy: 'Kay', title: 'Here', body: '');
      isOnScreen = false;
      await door.notify(askedBy: 'Kay', title: 'Away', body: '');
      await door.notify(
        askedBy: 'Kay',
        title: 'Quiet',
        body: '',
        isSilent: true,
      );
      expect(
        [for (final notice in fake.notices.shown.values) notice.isSilent],
        [true, false, true],
      );
    });

    test('a tap on a notice opens what it is about', () async {
      final door = doors();
      await door.notify(
        askedBy: 'Kay',
        title: 'Done',
        body: '',
        about: (agentId: 'k', sessionId: 's7'),
        isFromRoutine: true,
      );
      final notice = fake.notices.shown.values.single;
      final load = NoticeLoad.decode(notice.payload);
      expect(load.chat?.chatId, 's7');
      expect(load.chat?.agentId, 'k');
      expect(notice.topic, NoticeTopic.routines);
    });

    test('settings, light and vibration', () async {
      final door = doors();
      await door.openSettings(SettingsPage.battery);
      expect(fake.system.openedSettings, [NativeSettingsPage.battery]);
      expect(doors(isAndroid: false).settingsPages, {
        SettingsPage.app,
        SettingsPage.notifications,
      });
      await door.openSettings(SettingsPage.wifi);
      expect(fake.system.openedSettings.last, NativeSettingsPage.wifi);
      await expectLater(
        doors(isAndroid: false).openSettings(SettingsPage.wifi),
        throwsObstacle(Obstacle.unsupported),
      );
      await door.torch(isOn: true);
      expect(fake.device.isTorchOn, isTrue);
      isOnScreen = false;
      await door.vibrate();
      expect(fake.device.vibrations, 1);
    });
  });

  test('readings', () async {
    final system = _FullSystem();
    final now = DateTime.utc(2027, 1, 4, 12);
    Future<PhoneReadings> read({required bool isAndroid}) =>
        readPhone(system, isAndroid: isAndroid, now: () => now);
    final android = await read(isAndroid: true);
    expect(android.memoryFree, 2000);
    expect(
      (android.isMemoryLow, android.lowMemoryLimit, android.isDozing),
      (true, 500, true),
    );
    expect(android.storageFree, 40000);
    expect(android.upSince, DateTime.utc(2027, 1, 4, 11));
    final ios = await read(isAndroid: false);
    expect(
      (ios.storageTotal, ios.storageFree, ios.upSince),
      (null, null, null),
    );
    system.error = const NativeException(NativeErrorCode.failed, 'x');
    expect((await read(isAndroid: true)).memoryTotal, isNull);
  });
}
