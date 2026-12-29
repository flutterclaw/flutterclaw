import 'dart:async';

import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/permissions/device_permissions.dart';
import 'package:flutterclaw/device/permissions/permission_source.dart';
import 'package:logging/logging.dart';

final class _Source implements PermissionSource {
  PermissionState current = PermissionState.notAsked;
  PermissionState answer = PermissionState.granted;
  Object? error;
  Object? requestError;
  bool isSilent = false;
  Completer<void>? held;
  var requests = 0;

  @override
  SwitchState? switchState;

  @override
  Future<PermissionState> check() async {
    final state = current;
    await held?.future;
    if (isSilent) return Completer<PermissionState>().future;
    if (error case final error?) return Future.error(error);
    return state;
  }

  @override
  Future<PermissionState> request() async {
    requests++;
    if (isSilent) return Completer<PermissionState>().future;
    if (requestError ?? error case final error?) return Future.error(error);
    return answer;
  }
}

void main() {
  late _Source calendar;
  late _Source camera;
  late DevicePermissions permissions;
  var isOnScreen = true;
  var changes = 0;

  setUp(() {
    calendar = _Source();
    camera = _Source();
    isOnScreen = true;
    changes = 0;
    permissions = DevicePermissions(
      sources: {PhoneAbility.calendar: calendar, PhoneAbility.camera: camera},
      isOnScreen: () => isOnScreen,
      onChange: () => changes++,
      answerLimit: const Duration(milliseconds: 20),
      checkLimit: const Duration(milliseconds: 20),
    );
  });

  test('what has no source is granted, the rest unknown until read', () {
    expect(permissions.of(PhoneAbility.clipboard), PermissionState.granted);
    expect(permissions.of(PhoneAbility.calendar), PermissionState.notAsked);
  });

  test('the log says why the phone refused, without its words', () async {
    final lines = <String>[];
    final log = Logger.root.onRecord.listen((it) => lines.add(it.message));
    addTearDown(log.cancel);
    calendar.error = const NativeException(NativeErrorCode.permission, 'Ana');
    await permissions.refresh();
    await permissions.request(PhoneAbility.calendar);
    expect(lines, [
      'check calendar: NativeException permission',
      'request calendar: NativeException permission',
      'check calendar: NativeException permission',
    ]);
  });

  test('refresh reads and tells only about changes', () async {
    calendar.current = PermissionState.granted;
    await permissions.refresh();
    expect(permissions.of(PhoneAbility.calendar), PermissionState.granted);
    expect(changes, 1);
    await permissions.refresh();
    expect(changes, 1);
  });

  test('a failing check keeps what is known', () async {
    calendar.current = PermissionState.granted;
    await permissions.refresh();
    calendar.error = StateError('plugin');
    await permissions.refresh();
    expect(permissions.of(PhoneAbility.calendar), PermissionState.granted);
    calendar.error = null;
    calendar.current = PermissionState.denied;
    await permissions.refresh();
    expect(permissions.of(PhoneAbility.calendar), PermissionState.denied);
  });

  test('a refusal stays when a check says nobody asked', () async {
    calendar.answer = PermissionState.denied;
    expect(
      await permissions.request(PhoneAbility.calendar),
      PermissionState.denied,
    );
    await permissions.refresh();
    expect(permissions.of(PhoneAbility.calendar), PermissionState.denied);
    calendar.current = PermissionState.granted;
    await permissions.refresh();
    expect(permissions.of(PhoneAbility.calendar), PermissionState.granted);
  });

  test('a check that started before a request does not undo it', () async {
    final held = calendar.held = Completer<void>();
    final refresh = permissions.refresh();
    await permissions.request(PhoneAbility.calendar);
    held.complete();
    await refresh;
    expect(permissions.of(PhoneAbility.calendar), PermissionState.granted);
  });

  test('nothing is asked off screen or when already granted', () async {
    isOnScreen = false;
    expect(
      await permissions.request(PhoneAbility.calendar),
      PermissionState.notAsked,
    );
    expect(calendar.requests, 0);
    isOnScreen = true;
    calendar.current = PermissionState.granted;
    await permissions.refresh();
    await permissions.request(PhoneAbility.calendar);
    expect(calendar.requests, 0);
  });

  test('requests go one after the other', () async {
    await Future.wait([
      permissions.request(PhoneAbility.calendar),
      permissions.request(PhoneAbility.calendar),
    ]);
    expect(calendar.requests, 1);
  });

  test('a plugin error of a request leaves the state', () async {
    camera.error = StateError('x');
    expect(
      await permissions.request(PhoneAbility.camera),
      PermissionState.notAsked,
    );
  });

  test('a question or a check without an answer blocks nothing', () async {
    calendar.isSilent = true;
    camera.answer = PermissionState.granted;
    final refresh = permissions.refresh();
    expect(
      await Future.wait([
        permissions.request(PhoneAbility.calendar),
        permissions.request(PhoneAbility.camera),
      ]),
      [PermissionState.notAsked, PermissionState.granted],
    );
    await refresh;
    calendar
      ..isSilent = false
      ..current = PermissionState.granted;
    await permissions.refresh();
    expect(permissions.of(PhoneAbility.calendar), PermissionState.granted);
  });

  test('an answer the plugin did not pass on is read afterwards', () async {
    camera
      ..requestError = StateError('no answer')
      ..current = PermissionState.granted;
    expect(
      await permissions.request(PhoneAbility.camera),
      PermissionState.granted,
    );
  });

  group('a switch in the settings', () {
    late SwitchState? position;
    late int visits;
    late DevicePermissions switches;

    setUp(() {
      position = SwitchState.off;
      visits = 0;
      switches = DevicePermissions(
        sources: {
          PhoneAbility.screen: SwitchPermissionSource(
            read: () async => position,
            open: () async => visits++,
          ),
        },
        isOnScreen: () => true,
        onChange: () => changes++,
      );
    });

    test('that was only shown is not refused', () async {
      for (final state in [SwitchState.off, SwitchState.locked]) {
        position = state;
        expect(
          await switches.request(PhoneAbility.screen),
          PermissionState.notAsked,
        );
        await switches.refresh();
        expect(switches.of(PhoneAbility.screen), PermissionState.notAsked);
        expect(switches.switchOf(PhoneAbility.screen), state);
      }
      expect(visits, 2);
      position = null;
      await switches.refresh();
      expect(switches.of(PhoneAbility.screen), PermissionState.granted);
      expect(switches.switchOf(PhoneAbility.screen), isNull);
    });

    test('tells when only the reason changes', () async {
      await switches.refresh();
      changes = 0;
      position = SwitchState.locked;
      await switches.refresh();
      expect(changes, 1);
    });

    test('that the phone blocks is read again', () async {
      position = SwitchState.blocked;
      expect(
        await switches.request(PhoneAbility.screen),
        PermissionState.denied,
      );
      expect(visits, 0);
      position = SwitchState.off;
      await switches.refresh();
      expect(switches.of(PhoneAbility.screen), PermissionState.notAsked);
    });
  });

  test('an unavailable thing is told to the caller', () async {
    camera.error = const PhoneUnavailable(Obstacle.unsupported, 'none');
    await expectLater(
      permissions.request(PhoneAbility.camera),
      throwsA(isA<PhoneUnavailable>()),
    );
  });
}
