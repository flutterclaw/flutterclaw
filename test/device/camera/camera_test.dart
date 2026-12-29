import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/camera.dart';
import 'package:flutterclaw/device/camera/camera_hardware.dart';
import 'package:flutterclaw/device/camera/capture_show.dart';
import 'package:flutterclaw/device/camera/photos.dart';
import 'package:flutterclaw/device/camera/picker.dart';
import 'package:flutterclaw/device/camera/picture_files.dart';
import 'package:flutterclaw/device/camera/scan_formats.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

final class _Session implements CameraSession {
  _Session(this.folder, this.log);

  final Directory folder;
  final List<String> log;

  @override
  Widget get preview => const SizedBox();

  Future<String> _file(String name) async {
    final file = File('${folder.path}/$name');
    // A small picture without metadata.
    file.writeAsBytesSync([
      0xff, 0xd8, 0xff, 0xc0, 0, 8, 8, 0, 2, 0, 3, 1, 0xff, 0xd9, //
    ]);
    return file.path;
  }

  @override
  Future<String> takePicture() {
    log.add('take');
    return _file('raw.jpg');
  }

  @override
  Future<void> startRecording() async => log.add('start');

  @override
  Future<String> stopRecording() {
    log.add('stop');
    return _file('raw.mp4');
  }

  @override
  Future<void> close() async => log.add('close');
}

final class _Hardware implements CameraHardware {
  _Hardware(this.folder);

  final Directory folder;
  final log = <String>[];
  Completer<void>? held;

  @override
  Future<Set<CameraSide>> sides() async => {CameraSide.back};

  @override
  Future<CameraSession> open(
    CameraSide side, {
    required int maxSize,
    required bool withSound,
  }) async {
    log.add('open');
    await held?.future;
    return _Session(folder, log);
  }
}

final class _Stage implements CameraStage {
  CaptureShow? current;
  final phases = <(CapturePhase, int)>[];

  @override
  void open(CaptureShow show) {
    current = show;
    show.addListener(() => phases.add((show.phase, show.seconds)));
  }

  @override
  void close(CaptureShow show) => current = null;
}

final class _Picker implements SystemPicker {
  Picked? photo;
  final List<Duration?> lengths = [];
  List<Picked> chosen = [];
  (int?, int?)? asked;

  @override
  Future<Picked?> takePhoto({
    required int maxSize,
    required int quality,
  }) async => photo;

  @override
  Future<Picked?> takeVideo({Duration? maxLength}) async {
    lengths.add(maxLength);
    return null;
  }

  @override
  Future<List<Picked>> choosePhotos({
    required int limit,
    int? maxSize,
    int? quality,
  }) async {
    asked = (maxSize, quality);
    return chosen;
  }
}

void main() {
  late Directory folder;
  late _Hardware hardware;
  late _Picker picker;
  late _Stage stage;
  var isOnScreen = true;
  var isHearing = false;

  setUp(() {
    picker = _Picker();
    folder = Directory.systemTemp.createTempSync('camera');
    hardware = _Hardware(folder);
    stage = _Stage();
    isOnScreen = true;
    isHearing = false;
  });
  tearDown(() => folder.deleteSync(recursive: true));

  DeviceCamera camera() => DeviceCamera(
    hardware: hardware,
    stage: stage,
    picker: picker,
    files: PictureFiles(TemporaryFiles(base: () async => folder)),
    abilities: {PhoneAbility.camera},
    isOnScreen: () => isOnScreen,
    isMicrophoneInUse: () => isHearing,
  );

  test('an original photo stays as it is, in any format', () async {
    final photos = DevicePhotos(
      device: FakeDevice(),
      picker: picker,
      files: PictureFiles(TemporaryFiles(base: () async => folder)),
      abilities: {PhoneAbility.photos},
      isOnScreen: () => isOnScreen,
    );
    final bytes = [0, 0, 0, 24, ...'ftypheic place'.codeUnits, 1, 2, 3];
    Picked put(String name) {
      final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
      return Picked(file.path, name: name);
    }

    picker.chosen = [put('IMG_1.HEIC')];
    final original = (await photos.pick(original: true)).single;
    expect(picker.asked, (null, null));
    expect((original.mimeType, original.name), ('image/heic', 'IMG_1.HEIC'));
    expect(File(original.path).readAsBytesSync(), bytes);

    // Where it was taken cannot be removed from this one.
    picker.chosen = [put('IMG_2.HEIC')];
    await expectLater(photos.pick(), throwsA(isA<PhoneFailed>()));
    expect(picker.asked, (1600, 85));
    expect(File('${folder.path}/IMG_2.HEIC').existsSync(), isFalse);
  });

  test('every code of a picture is read, each once', () {
    final codes = scannedCodes(
      const BarcodeCapture(
        barcodes: [
          Barcode(rawValue: 'one', format: BarcodeFormat.qrCode),
          Barcode(format: BarcodeFormat.qrCode),
          Barcode(rawValue: '4006', format: BarcodeFormat.ean13),
          Barcode(rawValue: 'one', format: BarcodeFormat.qrCode),
        ],
      ),
    );
    expect(
      [for (final code in codes) (code.text, code.format)],
      [('one', 'qr'), ('4006', 'ean13')],
    );
  });

  Matcher unavailable(Obstacle obstacle) => throwsA(
    isA<PhoneUnavailable>().having((e) => e.obstacle, 'obstacle', obstacle),
  );

  const soon = Duration(milliseconds: 1);

  test('a picture: countdown, shutter, close, raw file gone', () async {
    final file = await camera().snap(askedBy: 'Claw', delay: soon);
    expect((file.width, file.height), (3, 2));
    expect(File(file.path).existsSync(), isTrue);
    expect(File('${folder.path}/raw.jpg').existsSync(), isFalse);
    expect(hardware.log, ['open', 'take', 'close']);
    expect(stage.current, isNull);
    expect(stage.phases.first.$1, CapturePhase.countdown);
  });

  test('a film is as long as asked', () async {
    final file = await camera().film(
      askedBy: 'Claw',
      duration: const Duration(milliseconds: 1200),
    );
    expect(file.mimeType, 'video/mp4');
    expect(hardware.log, ['open', 'start', 'stop', 'close']);
    expect(
      stage.phases
          .where((p) => p.$1 == CapturePhase.recording)
          .map((p) => p.$2),
      [2, 1],
    );
  });

  test('a film leaves the microphone to a user who speaks', () async {
    isHearing = true;
    Future<PhoneFile> film({required bool withSound}) =>
        camera().film(askedBy: 'Claw', duration: soon, withSound: withSound);
    await expectLater(film(withSound: true), unavailable(Obstacle.busy));
    expect(hardware.log, isEmpty);
    final file = await film(withSound: false);
    expect(file.mimeType, 'video/mp4');
  });

  test('the user stopping keeps nothing', () async {
    final result = camera().film(
      askedBy: 'Claw',
      duration: const Duration(minutes: 5),
    );
    final expected = expectLater(result, unavailable(Obstacle.dismissed));
    while (!hardware.log.contains('start')) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    stage.current!.onStop();
    await expected;
    expect(hardware.log, ['open', 'start', 'stop', 'close']);
    expect(File('${folder.path}/raw.mp4').existsSync(), isFalse);
  });

  test('cancelling ends at once and closes a camera that opens late', () async {
    hardware.held = Completer<void>();
    final cancel = CancelToken();
    final phone = camera();
    final result = phone.snap(askedBy: 'Claw', cancel: cancel);
    final expected = expectLater(result, throwsA(isA<CancelledException>()));
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    await expected;
    expect(stage.current, isNull);
    hardware.held!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(hardware.log, ['open', 'close']);
  });

  test('one use at a time', () async {
    hardware.held = Completer<void>();
    final phone = camera();
    final first = phone.snap(askedBy: 'a', delay: soon);
    await expectLater(phone.snap(askedBy: 'b'), unavailable(Obstacle.busy));
    await expectLater(phone.letUserTake(), unavailable(Obstacle.busy));
    hardware.held!.complete();
    await first;
    expect(await phone.letUserTake(), isNull);
  });

  test('the camera app hears how long a video may be', () async {
    const longest = Duration(minutes: 10);
    await camera().letUserTake(isVideo: true, maxLength: longest);
    expect(picker.lengths, [longest]);
  });

  test('nothing happens off screen', () async {
    isOnScreen = false;
    await expectLater(
      camera().snap(askedBy: 'a'),
      unavailable(Obstacle.needsScreen),
    );
    await expectLater(camera().scan(), unavailable(Obstacle.needsScreen));
    expect(hardware.log, isEmpty);
  });

  test('a scan answers with the code or with nothing', () async {
    final phone = camera();
    final read = phone.scan();
    await Future<void>.delayed(Duration.zero);
    stage.current!.finishScan(const ScannedCode('x', format: 'qr'));
    expect((await read)!.text, 'x');
    final closed = phone.scan();
    await Future<void>.delayed(Duration.zero);
    stage.current!.onStop();
    expect(await closed, isNull);
  });

  test('a scan ends with the call that asked for it', () async {
    final cancel = CancelToken();
    final scan = camera().scan(cancel: cancel);
    await pumpEventQueue();
    expect(stage.current, isNotNull);
    cancel.cancel();
    await expectLater(scan, throwsA(isA<CancelledException>()));
    expect(stage.current, isNull);
  });

  test('qualities stay within what the plugins re-encode', () {
    expect(jpegQuality(1), 99);
    expect(jpegQuality(0), 1);
    expect(jpegQuality(0.85), 85);
    expect(jpegQuality(double.nan), 85);
  });
}
