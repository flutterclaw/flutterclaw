import 'package:fc_native/fc_native.dart';
import 'package:fc_native/src/system.g.dart' show SystemHostApi;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plays the native half of one method.
void answer(String api, String method, Object? Function(List<Object?>?) reply) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel(
          'dev.flutter.pigeon.fc_native.$api.$method',
          SystemHostApi.pigeonChannelCodec,
        ),
        (message) async => reply(message as List<Object?>?),
      );
}

Matcher throwsNative(NativeErrorCode code) =>
    throwsA(isA<NativeException>().having((error) => error.code, 'code', code));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('without a native half', () {
    final native = Native.platform();

    test('wishes are ignored', () async {
      await native.system.setKeepAwake(true);
      await native.system.setScreenDimmed(true);
      await native.system.releaseLease('turn');
      await native.system.scheduleWake(null);
      await native.notices.setBadge(3);
      await native.notices.clearRuns();
      await native.screen.hideControlBar();
      await native.playing.hide();
    });

    test('questions get the least that is true', () async {
      expect(await native.posted.access(), PostedAccess.unsupported);
      expect(await native.places.access(), NativePlaceAccess.unsupported);
      expect(await native.screen.access(), ScreenAccess.unsupported);
      expect((await native.sandbox.status()).phase, SandboxPhase.unsupported);
      expect((await native.device.clock()).alarms, isFalse);
      expect(
        await native.device.photosPermission(),
        DevicePermission.unsupported,
      );
      expect(await native.notices.permission(), NoticePermission.denied);
      expect(await native.device.copyPicture('/a.jpg', maxSize: 9), isNull);
      expect(await native.hearing.transcribe('/a.ogg'), isNull);
      await native.hearing.cancel('/a.ogg');
      expect(await native.hearing.playable('/a.ogg'), '/a.ogg');
      final languages = await native.hearing.languages();
      expect(languages.all, isEmpty);
      expect(languages.offline, isNull);
      expect(await native.system.takeLaunch(), isNull);
      expect(await native.system.isServiceRunning(), isFalse);
      expect(await native.system.hasClipboardFiles(), isFalse);
    });

    test('the rest fails with one kind of error', () async {
      await expectLater(
        native.sandbox.install(),
        throwsNative(NativeErrorCode.unsupported),
      );
      await expectLater(
        native.device.dial('112'),
        throwsNative(NativeErrorCode.unsupported),
      );
    });

    test('streams are silent', () async {
      final errors = <Object>[];
      final subscription = native.system.events.listen(
        null,
        onError: errors.add,
      );
      await pumpEventQueue();
      await subscription.cancel();
      expect(errors, isEmpty);
    });
  });

  test('errors of the phone keep their reason', () async {
    answer('SystemHostApi', 'startService', (_) => ['background', 'No', null]);
    answer('SystemHostApi', 'hasUi', (_) => ['whatever', null, null]);
    final system = PlatformSystem();
    final notice = NativeServiceNotice(
      title: 'FlutterClaw',
      text: 'Ready',
      usesMicrophone: false,
    );
    await expectLater(
      system.startService(notice),
      throwsNative(NativeErrorCode.background),
    );
    await expectLater(system.hasUi(), throwsNative(NativeErrorCode.failed));
  });

  test('times cross as the contract says', () async {
    final sent = <List<Object?>?>[];
    answer('SystemHostApi', 'scheduleWake', (arguments) {
      sent.add(arguments);
      return [null];
    });
    final system = PlatformSystem();
    await system.scheduleWake(DateTime.fromMillisecondsSinceEpoch(1000));
    await system.scheduleWake(null);
    expect(sent, [
      [1000],
      [null],
    ]);
  });

  test('all listeners share one connection to the phone', () async {
    final control = <Object?>[];
    answer('SystemHostApi', 'events', (arguments) {
      control.add(arguments!.first);
      return [null];
    });
    final system = PlatformSystem();
    final first = system.events.listen(null);
    final second = system.events.listen(null);
    await pumpEventQueue();
    expect(control, ['listen']);
    await first.cancel();
    await pumpEventQueue();
    expect(control, ['listen']);
    await second.cancel();
    await pumpEventQueue();
    expect(control, ['listen', 'cancel']);
    await system.events.listen(null).cancel();
    await pumpEventQueue();
    expect(control, ['listen', 'cancel', 'listen', 'cancel']);
  });
}
