import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart'
    show
        NativeBackgroundLimits,
        NativeExit,
        NativeServiceRun,
        NativeServiceStartReason;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/outside/app_return.dart';
import 'package:flutterclaw/device/outside/browser_sheet.dart';
import 'package:flutterclaw/device/outside/file_picking.dart';
import 'package:flutterclaw/device/outside/handed_files.dart';
import 'package:flutterclaw/device/outside/phone_outside.dart';
import 'package:flutterclaw/device/outside/picture_note.dart';
import 'package:flutterclaw/device/outside/share_sheet.dart';

final class _Pickers implements SystemPickers {
  List<ChosenFile> chosen = [];
  Exception? error;
  bool chooses = true;
  final Map<String, List<int>> saved = {};

  /// What is there of the last process, each time somebody looks.
  List<List<ChosenFile>> left = [];

  @override
  Future<List<ChosenFile>> lost() async =>
      left.isEmpty ? const [] : left.removeAt(0);

  @override
  bool savesInPieces = true;

  /// The camera is open until the app ends.
  bool never = false;

  Future<List<ChosenFile>> _choose() async {
    if (never) return Completer<List<ChosenFile>>().future;
    if (error case final error?) throw error;
    return chosen;
  }

  @override
  Future<List<ChosenFile>> files({required bool several}) => _choose();

  @override
  Future<List<ChosenFile>> media({required bool several}) => _choose();

  @override
  Future<ChosenFile?> photo() async => (await _choose()).firstOrNull;

  @override
  Future<bool> save({
    required String name,
    required String mimeType,
    required Stream<Uint8List> data,
  }) async {
    if (!chooses) return false;
    saved[name] = [await for (final part in data) ...part];
    return true;
  }
}

final class _Browser implements BrowserSheet {
  Completer<void>? open;
  bool isThere = true;

  @override
  Future<void> show(Uri page) {
    if (!isThere) throw PlatformException(code: 'none');
    return (open = Completer()).future;
  }

  @override
  Future<void> close() async => open?.complete();
}

final class _Memory extends ChatFile {
  // ignore: prefer_const_constructors_in_immutables
  _Memory(String name, this.bytes, {this.error})
    : super(id: name, name: name, mimeType: 'text/plain');

  final List<int> bytes;
  final Trouble? error;

  @override
  Stream<List<int>> open() async* {
    yield bytes;
    if (error case final error?) throw error;
  }
}

Matcher _trouble(TroubleKind kind) =>
    throwsA(isA<Trouble>().having((trouble) => trouble.kind, 'kind', kind));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late TemporaryFiles files;
  late _Pickers pickers;
  late _Browser browser;
  late List<Uri> opened;
  late List<({String? text, List<String> paths, Rect? from})> shared;
  late Completer<bool>? sheet;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_outside_');
    files = TemporaryFiles(base: () async => directory);
    pickers = _Pickers();
    browser = _Browser();
    opened = [];
    shared = [];
    sheet = null;
  });
  tearDown(() => directory.deleteSync(recursive: true));

  final now = DateTime(2026, 10, 5, 12);
  PhoneOutside create({
    Future<NativeBackgroundLimits> Function()? limits,
    Future<NativeExit?> Function()? lastExit,
    Future<NativeServiceRun?> Function()? serviceRun,
    PictureNote? note,
  }) => PhoneOutside(
    lastExit: lastExit,
    serviceRun: serviceRun,
    note: note,
    pauses: List.filled(4, Duration.zero),
    now: () => now,
    files: files,
    sheet: ShareSheet(
      files: files,
      show: ({text, subject, paths = const [], from}) {
        shared.add((text: text, paths: paths, from: from));
        return sheet?.future ?? Future.value(true);
      },
    ),
    openSettings: () async {},
    limits: limits,
    browser: browser,
    pickers: pickers,
    openAddress: (address) async {
      opened.add(address);
      return address.scheme != 'nobody';
    },
    measure: (path) async => (3, 2),
    appReturn: () =>
        AppReturn(leaves: const Duration(milliseconds: 20), binding: binding),
  );

  ChosenFile file(String name, [String text = 'hello']) {
    final path = '${directory.path}/$name';
    File(path).writeAsStringSync(text);
    return ChosenFile(path: path, name: name);
  }

  test('Work in the background is free only without any limit', () async {
    Future<bool?> isFree({bool isExempt = true, bool isRestricted = false}) =>
        create(
          limits: () async => NativeBackgroundLimits(
            isExemptFromBatteryOptimization: isExempt,
            isBackgroundRestricted: isRestricted,
            isBackgroundRefreshOn: true,
          ),
        ).isFreeInBackground();

    expect(await isFree(), isTrue);
    expect(await isFree(isExempt: false), isFalse);
    expect(await isFree(isRestricted: true), isFalse);
    expect(await create().isFreeInBackground(), isNull);
    expect(
      await create(limits: () async => throw PlatformException(code: 'gone'))
          .isFreeInBackground(),
      isNull,
    );
  });

  test('Tells when the phone ended the agents, and why', () async {
    Future<StopReason?> reason(
      String reason, {
      bool wasInService = true,
      Duration ago = const Duration(hours: 1),
    }) async {
      final at = now.subtract(ago);
      final stop = await create(
        lastExit: () async => NativeExit(
          atMillis: at.millisecondsSinceEpoch,
          reason: reason,
          wasInService: wasInService,
        ),
      ).lastUnwantedStop();
      if (stop != null) expect(stop.at, at);
      return stop?.reason;
    }

    expect(await reason('memory'), StopReason.memory);
    expect(await reason('crash'), StopReason.failure);
    expect(await reason('anr'), StopReason.failure);
    expect(await reason('system'), StopReason.system);
    // The user or an update did it.
    expect(await reason('user'), isNull);
    expect(await reason('update'), isNull);
    expect(await reason('memory', wasInService: false), isNull);
    expect(await reason('memory', ago: const Duration(days: 4)), isNull);
    expect(await create().lastUnwantedStop(), isNull);
    expect(
      await create(lastExit: () async => throw PlatformException(code: 'gone'))
          .lastUnwantedStop(),
      isNull,
    );
  });

  group('The service', () {
    final start = DateTime(2027, 1, 4, 7);

    Future<ServiceRun?> story(
      NativeServiceStartReason reason, {
      Duration? gone,
      String? exit,
      Duration ended = Duration.zero,
    }) => create(
      serviceRun: () async => NativeServiceRun(
        startedAtMillis: start.millisecondsSinceEpoch,
        reason: reason,
        goneSinceMillis: gone == null
            ? null
            : start.subtract(gone).millisecondsSinceEpoch,
      ),
      lastExit: () async => exit == null
          ? null
          : NativeExit(
              atMillis: start.subtract(ended).millisecondsSinceEpoch,
              reason: exit,
              wasInService: true,
            ),
    ).serviceRun();

    const night = Duration(hours: 8);

    test('has a beginning and a reason', () async {
      final run = await story(NativeServiceStartReason.pulse);
      expect(run?.since, start);
      expect(run?.start, ServiceStart.recovery);
      expect(run?.outage, isNull);
      expect(await create().serviceRun(), isNull);
      expect(
        await create(
          serviceRun: () async => throw PlatformException(code: 'gone'),
        ).serviceRun(),
        isNull,
      );
    });

    test('was missed for a reason that is as good as can be known', () async {
      Future<OutageReason?> why(
        NativeServiceStartReason reason,
        String? exit,
      ) async => (await story(
        reason,
        gone: night,
        exit: exit,
        ended: const Duration(hours: 7),
      ))?.outage?.reason;
      const boot = NativeServiceStartReason.boot;
      const pulse = NativeServiceStartReason.pulse;
      expect(await why(boot, null), OutageReason.phoneOff);
      expect(await why(boot, 'system'), OutageReason.phoneOff);
      expect(await why(boot, 'memory'), OutageReason.memory);
      expect(await why(pulse, 'crash'), OutageReason.failure);
      expect(await why(pulse, 'system'), OutageReason.system);
      expect(await why(pulse, 'other'), OutageReason.unknown);
      expect(
        await why(NativeServiceStartReason.update, null),
        OutageReason.update,
      );
      // They wanted it.
      expect(await why(NativeServiceStartReason.app, 'user'), isNull);
    });

    test('was missed from its end, or else since it was last seen', () async {
      const reason = NativeServiceStartReason.boot;
      const hour = Duration(hours: 1);
      final known = await story(
        reason,
        gone: night,
        exit: 'memory',
        ended: hour,
      );
      expect(known?.outage?.from, start.subtract(hour));
      expect(known?.outage?.to, start);
      // An end from before that is about something else.
      final guessed = await story(
        reason,
        gone: hour,
        exit: 'memory',
        ended: night,
      );
      expect(guessed?.outage?.from, start.subtract(hour));
      expect(guessed?.outage?.reason, OutageReason.phoneOff);
      const moment = Duration(minutes: 20);
      expect((await story(reason, gone: moment))?.outage, isNull);
      final short = await story(
        reason,
        gone: moment,
        exit: 'memory',
        ended: const Duration(minutes: 3),
      );
      expect(short?.outage, isNull);
    });
  });

  group('The browser', () {
    test('is there until it is closed', () async {
      final outside = create();
      var isDone = false;
      final browsing = outside
          .browse(Uri.parse('https://example.com'))
          .whenComplete(() => isDone = true);
      await pumpEventQueue();
      expect(isDone, isFalse);
      await outside.closeBrowser();
      await browsing;
      expect(opened, isEmpty);
    });

    test('is another app where there is no sheet', () async {
      browser.isThere = false;
      await create().browse(Uri.parse('https://example.com'));
      expect(opened, hasLength(1));
    });

    test('shows pages of the web only', () async {
      for (final address in ['file:///etc/passwd', 'intent:x', 'https:///x']) {
        await expectLater(
          create().browse(Uri.parse(address)),
          _trouble(TroubleKind.notAnAddress),
        );
      }
      expect(opened, isEmpty);
    });
  });

  test('waiting for the user to come back', () async {
    void go(AppLifecycleState state) =>
        binding.handleAppLifecycleStateChanged(state);
    var isBack = false;
    final wait = AppReturn(
      binding: binding,
      leaves: const Duration(milliseconds: 20),
    ).wait().whenComplete(() => isBack = true);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.paused);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(isBack, isFalse);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.resumed);
    await wait;
  });

  group('Choosing', () {
    test('files become ours', () async {
      final chosen = file('trip.pdf');
      pickers.chosen = [chosen];
      final taken = (await create().pickFiles()).single as LocalFile;
      expect(
        (taken.name, taken.mimeType, taken.size),
        ('trip.pdf', 'application/pdf', 5),
      );
      expect(File(chosen.path).existsSync(), isFalse);
      expect(await utf8Of(taken), 'hello');
    });

    test('two files of the same name stay apart', () async {
      pickers.chosen = [file('a.txt')];
      final first = (await create().pickFiles()).single;
      pickers.chosen = [file('a.txt', 'other')];
      final second = (await create().pickFiles()).single;
      expect(first.id, isNot(second.id));
      expect(await utf8Of(first), 'hello');
    });

    test('pictures have a size', () async {
      pickers.chosen = [file('a.HEIC'), file('b.mov')];
      final [picture, video] = await create().pickPhotos();
      expect(
        (picture.mimeType, picture.width, picture.height),
        ('image/heic', 3, 2),
      );
      expect((video.mimeType, video.width), ('video/quicktime', null));
    });

    test('nothing is not an error, and a phone without a camera', () async {
      expect(await create().pickFiles(), isEmpty);
      expect(await create().pasteFiles(), isEmpty);
      expect(await create().takePicture(), isNull);
      pickers.error = PlatformException(code: 'no_available_camera');
      expect(await create().takePicture(), isNull);
    });

    test('what a plugin refuses', () async {
      for (final (code, kind) in [
        ('already_active', TroubleKind.busy),
        ('camera_access_denied', TroubleKind.notAllowed),
        ('whatever', TroubleKind.broken),
      ]) {
        pickers.error = PlatformException(code: code);
        await expectLater(create().takePicture(), _trouble(kind));
      }
    });
  });

  group('A picture for a chat, and the system ends the app', () {
    const chat = ChatRef(machineId: 'm', agentId: 'a', chatId: 'c');
    late Preferences preferences;
    late PictureNote note;

    setUp(() {
      preferences = Preferences.inMemory();
      note = PictureNote(preferences);
    });

    /// The next process has the same preferences.
    void restart() => note = PictureNote(preferences);
    PhoneOutside open() => create(note: note);

    Future<void> dieIn(Future<Object?> Function(PhoneOutside outside) pick) {
      pickers.never = true;
      pick(open()).ignore();
      return pumpEventQueue().then((_) {
        pickers.never = false;
        restart();
      });
    }

    test('is there for this chat at the next start, once', () async {
      await dieIn((outside) => outside.takePicture(chat: chat));
      // The plugin turns the picture while the app starts.
      pickers.left = [
        [],
        [file('a.jpg')],
      ];
      final lost = (await open().lostPictures())!;
      expect(lost.chat, chat);
      expect(lost.files.single.name, 'a.jpg');
      expect(await utf8Of(lost.files.single), 'hello');
      restart();
      pickers.left = [
        [file('b.jpg')],
      ];
      expect(await open().lostPictures(), isNull);
    });

    test('several from the library come as well', () async {
      await dieIn((outside) => outside.pickPhotos(chat: chat));
      pickers.left = [
        [file('a.jpg'), file('b.mov')],
      ];
      expect((await open().lostPictures())!.files, hasLength(2));
    });

    test('is not there when it was for an agent, or arrived', () async {
      await dieIn((outside) => outside.takePicture());
      final picture = file('a.jpg');
      pickers.left = [
        [picture],
      ];
      expect(await open().lostPictures(), isNull);
      expect(File(picture.path).existsSync(), isFalse);
      pickers.chosen = [file('b.jpg')];
      await open().takePicture(chat: chat);
      restart();
      expect(note.chat, isNull);
    });

    test('is not looked for any more when the user picks again', () async {
      await dieIn((outside) => outside.takePicture(chat: chat));
      final outside = open();
      final lost = outside.lostPictures();
      pickers
        ..never = true
        ..left = [
          [],
          [file('a.jpg')],
        ];
      const other = ChatRef(machineId: 'm', agentId: 'a', chatId: 'd');
      outside.takePicture(chat: other).ignore();
      expect(await lost, isNull);
      expect(note.chat, other);
    });
  });

  group('Sharing', () {
    test('gives copies with names of their own', () async {
      await create().share(
        files: [
          _Memory('a.txt', [1]),
          _Memory('A.txt', [2]),
        ],
      );
      final paths = shared.single.paths;
      expect(
        [for (final path in paths) path.split('/').last],
        ['a.txt', 'A 2.txt'],
      );
      expect(File(paths.last).readAsBytesSync(), [2]);
    });

    test('nothing, and one sheet at a time', () async {
      await create().share(text: '');
      expect(shared, isEmpty);
      sheet = Completer();
      final outside = create();
      final sharing = outside.share(text: 'Hi');
      await pumpEventQueue();
      await expectLater(outside.share(text: 'Ho'), _trouble(TroubleKind.busy));
      sheet!.complete(false);
      await sharing;
    });

    test('a file that breaks off is not shared', () async {
      await expectLater(
        create().share(
          files: [
            _Memory('a.txt', [1], error: const Trouble(TroubleKind.offline)),
          ],
        ),
        _trouble(TroubleKind.offline),
      );
      expect(shared, isEmpty);
      final left = directory.listSync(recursive: true).whereType<File>();
      expect(left, isEmpty);
    });

    testWidgets('points to the button', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(key: key, width: 40, height: 30),
        ),
      );
      await create().share(text: 'Hi', from: key.currentContext);
      expect(shared.single.from, const Rect.fromLTWH(0, 0, 40, 30));
    });
  });

  group('Saving', () {
    test('in pieces, or all of it', () async {
      for (final inPieces in [true, false]) {
        pickers.savesInPieces = inPieces;
        expect(await create().save(_Memory('../b.txt', [1, 2])), isTrue);
        expect(pickers.saved.remove('b.txt'), [1, 2]);
      }
      final left = directory.listSync(recursive: true).whereType<File>();
      expect(left, isEmpty);
    });

    test('nowhere', () async {
      pickers.chooses = false;
      expect(await create().save(_Memory('b.txt', [1])), isFalse);
    });
  });

  group('Files that are handed on', () {
    test('copies do not follow links', () async {
      final secret = file('secret').path;
      final link = '${directory.path}/link';
      Link(link).createSync(secret);
      await expectLater(
        files.copyOf(link, 'x'),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(await files.copyOf(secret, 'y')).readAsStringSync(), 'hello');
    });

    test('names', () {
      expect(plainName('../../etc/passwd'), 'passwd');
      expect(plainName('.hidden'), 'hidden');
      expect(plainName('a\u202Egpj.exe'), 'a_gpj.exe');
      expect(plainName('..'), 'file');
      expect(plainName('${'x' * 300}.jpeg'), endsWith('x.jpeg'));
      expect(plainName('${'x' * 300}.jpeg').length, 60);
    });
  });
}

Future<String> utf8Of(ChatFile file) async =>
    String.fromCharCodes([await for (final part in file.open()) ...part]);
