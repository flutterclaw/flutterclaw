import 'dart:io';
import 'dart:typed_data';

import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/fc_native.dart' show NativeErrorCode, NativeException;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/screen/jpeg_size.dart';
import 'package:flutterclaw/device/screen/phone_screen_control.dart';

native.ScreenElement _element(
  int id,
  String? text, {
  String role = 'Button',
  int left = 0,
  int top = 0,
  int width = 100,
  int height = 40,
  bool isEditable = false,
  bool isEnabled = true,
  bool isClickable = true,
  int? parent,
  int window = 0,
}) => native.ScreenElement(
  id: id,
  role: role,
  text: text,
  hint: null,
  resourceName: null,
  left: left,
  top: top,
  right: left + width,
  bottom: top + height,
  parent: parent,
  window: window,
  isClickable: isClickable,
  isEditable: isEditable,
  isScrollable: false,
  isChecked: null,
  isFocused: false,
  isEnabled: isEnabled,
  isPassword: false,
);

native.ScreenSnapshot _screen(
  List<native.ScreenElement> elements, {
  String app = 'com.example.mail',
  List<native.ScreenWindowApp> windowApps = const [],
}) => native.ScreenSnapshot(
  packageName: app,
  appName: 'Mail',
  isAllowed: true,
  windowId: 7,
  isDialog: false,
  isKeyboardOpen: true,
  width: 1080,
  height: 2400,
  elements: elements,
  windowApps: windowApps,
  wasTruncated: false,
);

/// The header of a JPEG of 720 by 1600 pixels.
final Uint8List _jpeg = Uint8List.fromList([
  0xff, 0xd8, //
  0xff, 0xe0, 0, 4, 0, 0,
  0xff, 0xc0, 0, 11, 8, 0x06, 0x40, 0x02, 0xd0, 1, 0, 0, 0,
]);

Matcher _unavailable(Obstacle obstacle) => throwsA(
  isA<PhoneUnavailable>().having((e) => e.obstacle, 'obstacle', obstacle),
);

void main() {
  late FakeScreen phone;
  late PhoneScreenControl control;
  late Directory directory;
  late List<ScreenStop> stops;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_screen_');
    phone = FakeScreen();
    stops = [];
    control = PhoneScreenControl(
      phone,
      files: TemporaryFiles(base: () async => directory),
      labels: () => native.ScreenBarLabels(
        stop: 'Parar',
        goOn: 'Seguir',
        paused: 'En pausa',
        asking: 'Esperando',
      ),
    );
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> begin() => control.begin(agent: 'Ada', onStopped: stops.add);

  group('Who has the screen', () {
    test('is shown with a way to stop it', () async {
      await expectLater(control.look(), _unavailable(Obstacle.dismissed));
      await begin();
      expect(phone.bar!.agentName, 'Ada');
      expect(phone.bar!.labels.stop, 'Parar');
      await control.show('Opening the mail');
      expect(phone.bar!.step, 'Opening the mail');
      await control.end();
      expect(phone.bar, isNull);
      expect(stops, isEmpty);
      await begin();
    });

    test('one agent at a time', () async {
      await begin();
      await expectLater(begin(), _unavailable(Obstacle.busy));
      expect(phone.bar, isNotNull);
    });

    test('the next one keeps its sign when the last one ends', () async {
      await begin();
      final ending = control.end();
      await begin();
      await ending;
      expect(phone.bar, isNotNull);
    });

    test('without permission', () async {
      for (final (access, obstacle) in [
        (native.ScreenAccess.off, Obstacle.switchedOff),
        (native.ScreenAccess.restricted, Obstacle.notAllowed),
        (native.ScreenAccess.blocked, Obstacle.notAllowed),
        (native.ScreenAccess.unsupported, Obstacle.unsupported),
      ]) {
        phone.allowed = access;
        await expectLater(begin(), _unavailable(obstacle));
      }
      phone.allowed = native.ScreenAccess.on;
      await begin();
    });

    test('switched on, but not started by Android', () async {
      await begin();
      phone.obstacle = const NativeException(NativeErrorCode.off, '');
      await expectLater(
        control.look(),
        throwsA(
          isA<PhoneUnavailable>().having(
            (it) => it.message,
            'message',
            contains('off and on again'),
          ),
        ),
      );
    });

    test(
      'a phone that sleeps wakes only when it may and has no code',
      () async {
        var mayWake = false;
        control = PhoneScreenControl(
          phone,
          files: TemporaryFiles(base: () async => directory),
          labels: () => native.ScreenBarLabels(
            stop: '',
            goOn: '',
            paused: '',
            asking: '',
          ),
          mayWake: () => mayWake,
        );
        phone
          ..isAsleep = true
          ..hasCode = true;
        await expectLater(begin(), _unavailable(Obstacle.needsScreen));
        mayWake = true;
        await expectLater(begin(), _unavailable(Obstacle.needsScreen));
        await expectLater(
          control.checkUnlocked(),
          _unavailable(Obstacle.needsScreen),
        );
        expect(phone.bar, isNull);
        phone.hasCode = false;
        await control.checkUnlocked();
        expect(phone.isAsleep, isTrue);
        await begin();
        expect(phone.isAsleep, isFalse);
      },
    );

    test('the user stops it, and it is said once', () async {
      await begin();
      await control.look();
      phone.end('stop');
      await pumpEventQueue();
      phone
        ..end('lock')
        ..setAccess(native.ScreenAccess.off);
      await pumpEventQueue();
      expect(stops, [ScreenStop.user]);
      await expectLater(
        control.tapElement(1),
        _unavailable(Obstacle.dismissed),
      );
    });

    test('the answer is faster than the event', () async {
      await begin();
      phone.obstacle = const NativeException(NativeErrorCode.stopped, '');
      await expectLater(control.look(), _unavailable(Obstacle.dismissed));
      expect(stops, [ScreenStop.user]);
    });

    test('the permission ends', () async {
      await begin();
      phone.setAccess(native.ScreenAccess.off);
      await pumpEventQueue();
      expect(stops, [ScreenStop.access]);
    });

    test('the screen goes off', () async {
      await begin();
      phone.end('lock');
      await pumpEventQueue();
      expect(stops, [ScreenStop.lock]);
    });

    test('is the user, who touches it and gives it back', () async {
      await begin();
      expect(await control.awaitTurn(), isFalse);
      await control.look();
      phone.pause();
      await expectLater(control.look(), throwsA(isA<ScreenPaused>()));
      await expectLater(control.tapElement(1), throwsA(isA<ScreenPaused>()));
      final turn = control.awaitTurn();
      phone.goOn();
      expect(await turn, isTrue);
      expect(await control.awaitTurn(), isFalse);
      await control.look();
      expect(stops, isEmpty);
    });

    test('waits for an answer of the user, and ends there', () async {
      await begin();
      await control.waitForUser(isWaiting: true);
      await expectLater(control.look(), throwsA(isA<ScreenPaused>()));
      await control.waitForUser(isWaiting: false);
      await control.look();
      phone.pause();
      final turn = control.awaitTurn();
      phone.end('stop');
      await expectLater(turn, _unavailable(Obstacle.dismissed));
      expect(stops, [ScreenStop.user]);
    });

    test('a locked phone', () async {
      await begin();
      phone.obstacle = const NativeException(NativeErrorCode.locked, '');
      await expectLater(control.look(), _unavailable(Obstacle.needsScreen));
    });
  });

  group('Looking', () {
    setUp(begin);

    test('in reading order, in plain words', () async {
      phone.view = _screen([
        _element(0, 'Send', left: 900, top: 105),
        _element(1, 'Below', top: 400, role: 'MaterialCardView'),
        _element(2, 'To', left: 10, top: 100, role: 'EditText'),
        _element(3, 'Off', top: 600, isEnabled: false),
      ]);
      final view = await control.look();
      expect(
        [for (final e in view.elements) (e.id, e.kind)],
        [
          (2, 'text field'),
          (0, 'button'),
          (1, 'material card view'),
          (3, 'button'),
        ],
      );
      expect(view.elements.last.isClickable, isFalse);
      expect((view.window, view.isKeyboardOpen), (7, true));
    });

    test('window by window, and a row with what is written in it', () async {
      native.ScreenElement text(int id, String text, int parent, int top) =>
          _element(
            id,
            text,
            role: 'TextView',
            parent: parent,
            top: top,
            window: 1,
            isClickable: false,
          );
      phone.view = _screen([
        _element(0, 'Delete', top: 900),
        _element(1, null, role: 'RecyclerView', window: 1, isClickable: false),
        _element(2, null, role: 'LinearLayout', window: 1, parent: 1),
        text(3, 'Vera', 2, 5),
        text(4, '9:14', 2, 6),
        _element(5, null, role: 'ImageView', window: 1, parent: 2),
        _element(6, 'Ana, unread', role: 'View', window: 1, top: 100),
        text(7, 'Ana', 6, 100),
        _element(8, null, role: 'View', window: 1, top: 200),
        for (var i = 9; i < 17; i++) text(i, 'Line $i', 8, 200 + i),
      ]);
      final elements = (await control.look()).elements;
      expect(
        [
          for (final e in elements.take(5))
            (e.id, e.layer, e.text, e.inside.join(' ')),
        ],
        [
          (0, 0, 'Delete', ''),
          (1, 1, null, ''),
          (2, 1, null, 'Vera 9:14'),
          (5, 1, null, ''),
          (6, 1, 'Ana, unread', ''),
        ],
      );
      // A page that can be touched as a whole stays a page.
      expect(elements, hasLength(5 + 9));
      expect((elements[2].width, elements[2].height), (100, 40));
    });

    test(
      'with a picture that has the numbers, where the app allows it',
      () async {
        phone.picture = native.ScreenShot(
          jpeg: _jpeg,
          width: 720,
          height: 1600,
          isSame: true,
        );
        final shot = await control.picture(
          marks: const [
            ScreenMark(
              4,
              ScreenElement(
                id: 9,
                kind: 'button',
                x: 60,
                y: 80,
                width: 40,
                height: 20,
              ),
            ),
          ],
        );
        expect(
          (shot!.file.width, shot.file.height, shot.isSame),
          (720, 1600, true),
        );
        expect(File(shot.file.path).readAsBytesSync(), _jpeg);
        final mark = phone.marks.single;
        expect(
          (mark.number, mark.left, mark.top, mark.right, mark.bottom),
          (4, 40, 70, 80, 90),
        );
        phone.obstacle = const NativeException(NativeErrorCode.failed, '');
        expect(await control.picture(), isNull);
      },
    );

    test('whose the windows of a divided screen are', () async {
      phone.view = _screen(
        [_element(1, 'Route'), _element(2, 'Send', window: 1)],
        windowApps: [
          native.ScreenWindowApp(packageName: 'com.maps', name: 'Maps'),
          native.ScreenWindowApp(
            packageName: 'com.chat',
            name: 'Chat',
            care: native.ScreenCare.secrets,
          ),
        ],
      );
      final view = await control.look();
      expect(
        [for (final it in view.elements) view.appOf(it).name],
        ['Maps', 'Chat'],
      );
      expect(view.cares, {'com.chat': AppCare.secrets});
    });

    test('a picture of something else has no size', () {
      expect(jpegSize(Uint8List(0)), isNull);
      expect(jpegSize(Uint8List.fromList(List.filled(40, 7))), isNull);
      expect(jpegSize(Uint8List.sublistView(_jpeg, 0, 12)), isNull);
    });
  });

  group('Touching', () {
    setUp(() async {
      await begin();
      phone.view = _screen([
        _element(0, 'Reply'),
        _element(1, 'Reply', top: 500),
        _element(2, 'Hi', top: 900, isEditable: true, role: 'EditText'),
      ]);
    });

    test('needs a look before', () async {
      await expectLater(
        control.touch(const [ScreenFinger(5, 5)]),
        throwsA(isA<PhoneFailed>()),
      );
      expect(phone.actions, isEmpty);
    });

    test('in every way', () async {
      await control.allow({'com.example.mail'});
      expect(phone.allowedApps, {'com.example.mail'});
      await control.look(isSettled: true);
      expect(phone.settled, 1);
      expect(await control.awaitChange(const Duration(seconds: 1)), isTrue);
      await control.tapElement(1);
      await control.tapElement(1, isLong: true);
      phone.takesText = false;
      expect(await control.type(2, 'Yes', isAdded: true), isFalse);
      await control.touch(const [
        ScreenFinger(1, 2, toX: 3, toY: 4, hold: Duration(milliseconds: 600)),
      ]);
      expect(
        await control.scroll(ScreenDirection.down, element: 1),
        ScreenScroll.moved,
      );
      await control.openLink('com.example.mail', Uri.parse('mail://1'));
      expect(phone.actions, [
        'tapElement 1',
        'holdElement 1',
        'addText 2 Yes',
        'touch 1,2>3,4 0+600+60',
        'scroll down 1',
        'openLink com.example.mail mail://1',
      ]);
    });

    test('touches nothing when another app has come to the front', () async {
      await control.look();
      phone.view = _screen([
        _element(0, 'Reply'),
        _element(2, 'Hi', isEditable: true, role: 'EditText'),
      ], app: 'com.google.android.permissioncontroller');
      for (final touch in [
        () => control.tapElement(0),
        () => control.touch(const [ScreenFinger(5, 5)]),
        () => control.type(2, 'x'),
        () => control.scroll(ScreenDirection.down),
        () => control.press(ScreenKey.enter),
      ]) {
        await expectLater(touch(), throwsA(isA<PhoneFailed>()));
      }
      expect(phone.actions, isEmpty);
      await control.press(ScreenKey.back);
      expect(phone.actions, ['press back']);
    });

    test('is refused in protected apps', () async {
      await control.look();
      phone.obstacle = const NativeException(NativeErrorCode.protected, '');
      await expectLater(
        control.touch(const [ScreenFinger(5, 5)]),
        throwsA(isA<PhoneFailed>()),
      );
      expect(stops, isEmpty);
    });
  });
}
