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
  String text, {
  String role = 'Button',
  int left = 0,
  int top = 0,
  int width = 100,
  int height = 40,
  bool isEditable = false,
  bool isEnabled = true,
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
  depth: 1,
  isClickable: true,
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
}) => native.ScreenSnapshot(
  packageName: app,
  appName: 'Mail',
  width: 1080,
  height: 2400,
  elements: elements,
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
      await expectLater(control.tap(1, 1), _unavailable(Obstacle.dismissed));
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
      await expectLater(control.tap(1, 1), throwsA(isA<ScreenPaused>()));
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
      expect(view.picture, isNull);
    });

    test('with a picture, where the app allows it', () async {
      phone.picture = _jpeg;
      final view = await control.look(withPicture: true);
      expect((view.picture!.width, view.picture!.height), (720, 1600));
      expect(File(view.picture!.path).readAsBytesSync(), _jpeg);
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
      await expectLater(control.tap(5, 5), throwsA(isA<PhoneFailed>()));
      expect(phone.actions, isEmpty);
    });

    test('finds what was seen under its new number', () async {
      await control.look();
      phone.view = _screen([
        _element(0, 'New mail'),
        _element(1, 'Reply', top: 100),
        _element(2, 'Reply', top: 600),
        _element(3, 'Hi you', top: 1000, isEditable: true, role: 'EditText'),
      ]);
      await control.tapElement(1);
      await control.type(2, 'Yes');
      await control.tapElement(1, isLong: true);
      expect(phone.actions, [
        'tapElement 2',
        'setText 3 Yes',
        'tap 50 620 700',
      ]);
    });

    test('leaves alone what is gone or says something else', () async {
      await control.look();
      phone.view = _screen([_element(0, 'Pay')]);
      await expectLater(control.tapElement(0), throwsA(isA<PhoneFailed>()));
      await expectLater(control.tapElement(99), throwsA(isA<PhoneFailed>()));
      expect(phone.actions, isEmpty);
    });

    test('touches nothing when another app has come to the front', () async {
      await control.look();
      phone.view = _screen([
        _element(0, 'Reply'),
        _element(2, 'Hi', isEditable: true, role: 'EditText'),
      ], app: 'com.google.android.permissioncontroller');
      for (final touch in [
        () => control.tapElement(0),
        () => control.tap(5, 5),
        () => control.type(2, 'x'),
        () => control.swipe(fromX: 1, fromY: 1, toX: 2, toY: 2),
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
      await expectLater(control.tap(5, 5), throwsA(isA<PhoneFailed>()));
      expect(stops, isEmpty);
    });
  });
}
