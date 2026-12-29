import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/body/health_store.dart';
import 'package:flutterclaw/device/permissions/abilities.dart';
import 'package:flutterclaw/device/permissions/guard.dart';
import 'package:flutterclaw/device/permissions/plugin_permissions.dart';
import 'package:flutterclaw/device/permissions/status_mapping.dart';
import 'package:geolocator/geolocator.dart';

NativeInfo _info({
  String osVersion = '17.5',
  int apiLevel = 0,
  String flavor = 'ios',
  bool sandbox = false,
  bool screen = false,
}) => NativeInfo(
  osVersion: osVersion,
  apiLevel: apiLevel,
  manufacturer: 'Acme',
  model: 'One',
  deviceName: '',
  isTablet: false,
  appVersion: '2.0.0',
  buildNumber: '7',
  packageName: 'ai.flutterclaw',
  flavor: flavor,
  hasSandbox: sandbox,
  hasScreenControl: screen,
  hasLiveRuns: false,
);

void main() {
  test('answers of the plugins', () {
    expect(
      calendarState(CalendarPermissionStatus.writeOnly),
      PermissionState.notAsked,
    );
    expect(
      contactsState(book.PermissionStatus.denied, isAnswer: false),
      PermissionState.notAsked,
    );
    expect(
      contactsState(book.PermissionStatus.denied, isAnswer: true),
      PermissionState.denied,
    );
    expect(
      locationState(
        LocationPermission.whileInUse,
        isAnswer: false,
        isApproximate: true,
      ),
      PermissionState.limited,
    );
    expect(
      locationState(
        LocationPermission.denied,
        isAnswer: false,
        isApproximate: false,
      ),
      PermissionState.notAsked,
    );
    expect(
      cameraState(2, isAnswer: false, isAndroid: true),
      PermissionState.notAsked,
    );
    expect(
      cameraState(2, isAnswer: false, isAndroid: false),
      PermissionState.denied,
    );
  });

  test('iOS has reminders and shortcuts, Android apps and screen', () {
    final apple = abilitiesOf(_info(), isAndroid: false);
    expect(
      apple,
      containsAll([PhoneAbility.reminders, PhoneAbility.shortcuts]),
    );
    expect(apple, isNot(contains(PhoneAbility.alarms)));
    expect(
      abilitiesOf(_info(osVersion: '26.1'), isAndroid: false),
      contains(PhoneAbility.alarms),
    );

    final full = abilitiesOf(
      _info(apiLevel: 34, flavor: 'full', sandbox: true, screen: true),
      isAndroid: true,
    );
    expect(
      full,
      containsAll([
        PhoneAbility.apps,
        PhoneAbility.screen,
        PhoneAbility.notifications,
        PhoneAbility.shell,
        PhoneAbility.health,
      ]),
    );
    final old = abilitiesOf(
      _info(apiLevel: 26, flavor: 'play'),
      isAndroid: true,
    );
    expect(old, isNot(contains(PhoneAbility.health)));
    expect(old, isNot(contains(PhoneAbility.notifications)));
    // Opening an app is no more than what the user could do as well.
    expect(old, contains(PhoneAbility.apps));
    expect(old, isNot(contains(PhoneAbility.screen)));
  });

  test('an iPad does not offer what it lacks', () async {
    final device = FakeDevice()..allowed = DevicePermission.unsupported;
    Future<Set<PhoneAbility>> lacking({
      bool isAndroid = false,
      Future<bool> Function()? hasHealth,
    }) => lackingHere(
      isAndroid: isAndroid,
      device: device,
      hasHealth: hasHealth ?? () async => false,
    );
    expect(await lacking(), {PhoneAbility.health, PhoneAbility.motion});
    expect(await lacking(isAndroid: true), isEmpty);
    device.allowed = DevicePermission.notDetermined;
    expect(await lacking(hasHealth: () async => true), isEmpty);
    // Nobody knows, so using it tells.
    expect(
      await lacking(hasHealth: () async => throw MissingPluginException()),
      isEmpty,
    );
  });

  test('HealthKit is asked for over the channel of health', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('flutter_health');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(
            channel,
            (call) async => call.method != 'checkIfHealthDataAvailable',
          );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await hasHealthKit(), isFalse);
  });

  test(
    'the camera permission goes over the channel of mobile_scanner',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel(
        'dev.steenbakker.mobile_scanner/scanner/method',
      );
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return call.method == 'state' ? 0 : true;
          });
      const plugins = SystemPluginPermissions();
      expect(await plugins.camera(ask: false), 0);
      expect(await plugins.camera(ask: true), 1);
      expect(calls, ['state', 'request']);
    },
  );

  test('errors become those of the contract', () async {
    Future<Object> thrown(Object error) async {
      try {
        await guard<void>('do it', () => Future.error(error));
      } on Object catch (caught) {
        return caught;
      }
      return 'nothing';
    }

    expect(
      await thrown(const NativeException(NativeErrorCode.permission, 'm')),
      isA<PhoneUnavailable>().having(
        (e) => e.obstacle,
        'obstacle',
        Obstacle.notAllowed,
      ),
    );
    expect(
      await thrown(const NativeException(NativeErrorCode.background, 'm')),
      isA<PhoneUnavailable>().having(
        (e) => e.obstacle,
        'obstacle',
        Obstacle.needsScreen,
      ),
    );
    expect(
      await thrown(PlatformException(code: 'x', message: 'secret')),
      isA<PhoneFailed>().having(
        (e) => e.message,
        'message',
        isNot(contains('secret')),
      ),
    );
    expect(await thrown(const CancelledException()), isA<CancelledException>());
    expect(await thrown(StateError('x')), isA<PhoneFailed>());
  });
}
