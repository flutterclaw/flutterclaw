import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/picker.dart';
import 'package:flutterclaw/device/outside/lost_answer.dart';
import 'package:image_picker/image_picker.dart';

/// Never answers, as after Android ended the window that asked.
final class _LostPicker extends ImagePicker {
  LostDataResponse kept = LostDataResponse.empty();

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) => Completer<XFile?>().future;

  @override
  Future<LostDataResponse> retrieveLostData() async => kept;
}

const _leaving = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const grace = Duration(milliseconds: 5);

  void pass(List<AppLifecycleState> states) =>
      states.forEach(binding.handleAppLifecycleStateChanged);

  /// The user swipes the app away and opens it again.
  void changeWindow() => pass([
    ..._leaving,
    AppLifecycleState.detached,
    AppLifecycleState.resumed,
  ]);

  setUp(() => pass([AppLifecycleState.resumed]));

  Future<String> ask(Future<String> answer) =>
      unlessLost(answer, orElse: () => 'lost', grace: grace);

  test('a new window ends the wait', () async {
    final asked = ask(Completer<String>().future);
    changeWindow();
    expect(await asked, 'lost');
  });

  test('the same window goes on waiting', () async {
    final answer = Completer<String>();
    final asked = ask(answer.future);
    pass([
      ..._leaving,
      ..._leaving.reversed.skip(1),
      AppLifecycleState.resumed,
    ]);
    await Future<void>.delayed(grace * 4);
    answer.complete('chosen');
    expect(await asked, 'chosen');
  });

  test('an answer or an error in time counts', () async {
    expect(await ask(Future.value('chosen')), 'chosen');
    await expectLater(
      ask(Future.error(PlatformException(code: 'x'))),
      throwsA(isA<PlatformException>()),
    );
  });

  group('A photo whose window went', () {
    late _LostPicker plugin;

    setUp(() => plugin = _LostPicker());

    Future<Picked?> take() {
      final taken = SystemImagePicker(
        picker: plugin,
        grace: grace,
      ).takePhoto(maxSize: 100, quality: 80);
      changeWindow();
      return taken;
    }

    test('is found again', () async {
      plugin.kept = LostDataResponse(files: [XFile('/cache/a.jpg')]);
      expect((await take())?.path, '/cache/a.jpg');
    });

    test('is an error when nothing was kept', () async {
      await expectLater(take(), throwsA(isA<AnswerLost>()));
    });
  });
}
