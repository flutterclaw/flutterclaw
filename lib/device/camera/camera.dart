import 'dart:async';

import 'package:camera/camera.dart' show CameraException;
import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';
import 'camera_hardware.dart';
import 'capture_show.dart';
import 'picker.dart';
import 'picture_files.dart';
import 'scan_formats.dart';
import 'temp_files.dart';

/// The camera, as agents and the user use it. Whenever an agent uses it, a page
/// above everything says which one and offers to stop it.
final class DeviceCamera implements Camera {
  DeviceCamera({
    required this._hardware,
    required this._stage,
    required this._picker,
    required this._files,
    required this._abilities,
    required this._isOnScreen,
    required this._isMicrophoneInUse,
    this._clock = const SystemClock(),
    this._analyze = analyzePicture,
  });

  final CameraHardware _hardware;
  final CameraStage _stage;
  final SystemPicker _picker;
  final PictureFiles _files;
  final Set<PhoneAbility> _abilities;
  final bool Function() _isOnScreen;

  /// While the user speaks to the app, a film with sound would take the
  /// microphone away from them.
  final bool Function() _isMicrophoneInUse;
  final Clock _clock;

  /// Finds the codes in a picture file.
  final Future<List<ScannedCode>> Function(String path) _analyze;

  var _inUse = false;

  /// Ends when the camera of an abandoned opening is closed.
  Future<void> _released = Future.value();

  /// The shortest time the page is up before a picture: the user has to see it
  /// and the camera has to find its exposure.
  static const _settle = Duration(milliseconds: 500);
  static const _filmDelay = Duration(seconds: 3);
  static const _patience = Duration(seconds: 15);

  @override
  Future<Set<CameraSide>> sides() =>
      _run('look for the cameras', _hardware.sides);

  @override
  Future<PhoneFile> snap({
    required String askedBy,
    CameraSide side = CameraSide.back,
    int maxSize = 1600,
    double quality = 0.85,
    Duration delay = const Duration(seconds: 3),
    CancelToken? cancel,
  }) => _run('take a picture', () {
    final show = CaptureKind.picture;
    return _capture(show, askedBy, cancel, (show, stop) async {
      final session = await _open(side, maxSize, false, stop);
      try {
        await _count(
          show,
          stop,
          delay < _settle ? _settle : delay,
          CapturePhase.countdown,
          session,
        );
        show.show(CapturePhase.saving);
        final path = await _inTime(session.takePicture(), late: discard);
        if (stop.isCancelled) {
          await discard(path);
          stop.throwIfCancelled();
        }
        return await _files.picture(path, takenAt: _clock.now().toLocal());
      } finally {
        show.hidePreview();
        await session.close();
      }
    });
  });

  @override
  Future<PhoneFile> film({
    required String askedBy,
    required Duration duration,
    CameraSide side = CameraSide.back,
    bool withSound = true,
    CancelToken? cancel,
  }) => _run('film', () {
    if (duration <= Duration.zero) {
      throw const PhoneFailed('A video needs a length.');
    }
    if (withSound && _isMicrophoneInUse()) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'The user is speaking to the app. Try again in a moment, or film '
        'without sound.',
      );
    }
    final kind = withSound ? CaptureKind.videoWithSound : CaptureKind.video;
    return _capture(kind, askedBy, cancel, (show, stop) async {
      final session = await _open(side, 1600, withSound, stop);
      var isRecording = false;
      String? path;
      try {
        await _count(show, stop, _filmDelay, CapturePhase.countdown, session);
        final start = _clock.now().toLocal();
        isRecording = true;
        await _inTime(session.startRecording());
        await _count(show, stop, duration, CapturePhase.recording, session);
        show.show(CapturePhase.saving);
        isRecording = false;
        path = await _inTime<String>(session.stopRecording(), late: discard);
        stop.throwIfCancelled();
        final file = await _files.video(
          path,
          duration: duration,
          takenAt: start,
        );
        path = null;
        return file;
      } finally {
        // What was stopped half way is not kept.
        if (isRecording) path = await _abandon(session);
        if (path != null) await discard(path);
        show.hidePreview();
        await session.close();
      }
    });
  });

  @override
  Future<PhoneFile?> letUserTake({
    bool isVideo = false,
    Duration? maxLength,
    int maxSize = 1600,
    double quality = 0.85,
  }) => _run('open the camera', () async {
    _checkOnScreen();
    _claim();
    try {
      final picked = isVideo
          ? await _picker.takeVideo(maxLength: maxLength)
          : await _picker.takePhoto(
              maxSize: maxSize,
              quality: jpegQuality(quality),
            );
      if (picked == null) return null;
      final now = _clock.now().toLocal();
      return isVideo
          ? await _files.video(picked.path, takenAt: now)
          : await _files.picture(picked.path, takenAt: now);
    } finally {
      _inUse = false;
    }
  });

  @override
  Future<ScannedCode?> scan({CancelToken? cancel}) => _run('scan a code', () {
    return _scan(cancel ?? CancelToken.never);
  });

  @override
  Future<List<ScannedCode>> readCodes(String path) =>
      _run('read codes', () => _analyze(path));

  Future<ScannedCode?> _scan(CancelToken cancel) async {
    cancel.throwIfCancelled();
    _checkOnScreen();
    _claim();
    late final CaptureShow show;
    show = CaptureShow(
      kind: CaptureKind.scan,
      onStop: () => show.finishScan(null),
    );
    try {
      await cancel.race(_released);
      _stage.open(show);
      return await cancel.race(show.scanned);
    } finally {
      _stage.close(show);
      show.dispose();
      _inUse = false;
    }
  }

  /// The camera of some phones stops answering. Whoever waits for it would keep
  /// it, and the page over the app, for ever. [late] gets what comes after all.
  static Future<T> _inTime<T>(Future<T> work, {void Function(T)? late}) =>
      work.timeout(
        _patience,
        onTimeout: () {
          if (late != null) work.then(late, onError: (Object _) {}).ignore();
          throw const PhoneFailed('The camera does not answer. Try again.');
        },
      );

  Future<T> _run<T>(String what, Future<T> Function() call) =>
      guard(what, () async {
        requireAbility(_abilities, PhoneAbility.camera);
        try {
          return await call();
        } on CameraException catch (error) {
          throw cameraError(error);
        }
      });

  void _checkOnScreen() {
    if (_isOnScreen()) return;
    throw const PhoneUnavailable(
      Obstacle.needsScreen,
      'The app has to be open to use the camera. Ask the user to open '
      'FlutterClaw and try again.',
    );
  }

  void _claim() {
    if (_inUse) {
      throw const PhoneUnavailable(Obstacle.busy, 'The camera is in use.');
    }
    _inUse = true;
  }

  Future<T> _capture<T>(
    CaptureKind kind,
    String askedBy,
    CancelToken? cancel,
    Future<T> Function(CaptureShow show, CancelToken stop) body,
  ) async {
    cancel?.throwIfCancelled();
    _checkOnScreen();
    _claim();
    final stop = (cancel ?? CancelToken.never).child();
    var byUser = false;
    final show = CaptureShow(
      kind: kind,
      askedBy: askedBy,
      onStop: () {
        byUser = true;
        stop.cancel();
      },
    );
    try {
      _stage.open(show);
      return await body(show, stop);
    } on CancelledException {
      if (byUser && !(cancel?.isCancelled ?? false)) {
        throw const PhoneUnavailable(
          Obstacle.dismissed,
          'The user stopped the camera or left the app.',
        );
      }
      rethrow;
    } finally {
      _stage.close(show);
      show.dispose();
      stop.dispose();
      _inUse = false;
    }
  }

  Future<CameraSession> _open(
    CameraSide side,
    int maxSize,
    bool withSound,
    CancelToken stop,
  ) async {
    await stop.race(_released);
    final opening = _hardware.open(
      side,
      maxSize: maxSize,
      withSound: withSound,
    );
    try {
      return await stop.race(opening);
    } on CancelledException {
      // It still opens, and has to be closed then.
      _released = opening
          .then((session) => session.close(), onError: (Object _) {})
          .timeout(_patience, onTimeout: () {});
      rethrow;
    }
  }

  /// Shows the seconds that are left of [length].
  Future<void> _count(
    CaptureShow show,
    CancelToken stop,
    Duration length,
    CapturePhase phase,
    CameraSession session,
  ) async {
    var left = length;
    final preview = session.preview;
    while (left > Duration.zero) {
      const second = Duration(seconds: 1);
      final rest = Duration(microseconds: left.inMicroseconds % 1000000);
      final step = left < second
          ? left
          : rest == Duration.zero
          ? second
          : rest;
      show.show(
        phase,
        seconds: (left.inMicroseconds / 1000000).ceil(),
        preview: preview,
      );
      await stop.delay(step);
      left -= step;
    }
    stop.throwIfCancelled();
  }

  /// Ends a recording that nobody waits for any more.
  Future<String?> _abandon(CameraSession session) async {
    try {
      return await _inTime<String>(session.stopRecording(), late: discard);
    } on Exception {
      // Nothing to keep; the camera is closed next.
      return null;
    }
  }
}

/// JPEG quality from 0 to 1 as the 1 to 99 of the plugins, which keep the file
/// as it was for 100.
int jpegQuality(double quality) =>
    (quality.isNaN ? 85 : (quality * 100).round()).clamp(1, 99);
