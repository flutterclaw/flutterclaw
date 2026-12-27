/// What the camera page shows, and the place where it is shown.
library;

import 'dart:async';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

enum CaptureKind { picture, video, videoWithSound, scan }

enum CapturePhase { opening, countdown, recording, saving }

/// One use of the camera that the user sees. It changes while it goes on.
final class CaptureShow extends ChangeNotifier {
  CaptureShow({required this.kind, required this.onStop, this.askedBy});

  final CaptureKind kind;

  /// The agent that uses the camera. Null when the user does, to scan a code.
  final String? askedBy;

  /// The user wants it to end.
  final VoidCallback onStop;

  CapturePhase _phase = CapturePhase.opening;
  int _seconds = 0;
  Widget? _preview;
  final _scanned = Completer<ScannedCode?>();

  CapturePhase get phase => _phase;

  /// Left of the countdown or the recording.
  int get seconds => _seconds;

  /// What the camera sees, once it is open.
  Widget? get preview => _preview;

  /// The code that was read, or null when the user closed the page.
  Future<ScannedCode?> get scanned => _scanned.future;

  void show(CapturePhase phase, {int seconds = 0, Widget? preview}) {
    _phase = phase;
    _seconds = seconds;
    _preview = preview ?? _preview;
    notifyListeners();
  }

  /// Before the camera is closed: its picture cannot be drawn after that.
  void hidePreview() {
    if (_preview == null) return;
    _preview = null;
    notifyListeners();
  }

  void finishScan(ScannedCode? code) {
    if (!_scanned.isCompleted) _scanned.complete(code);
  }
}

/// Puts the camera page above everything in the app.
abstract interface class CameraStage {
  /// Throws when no window could show it, or it shows something else.
  void open(CaptureShow show);

  void close(CaptureShow show);
}

/// The [CameraStage] behind the widget that the app wraps around its pages.
final class StageController extends ChangeNotifier implements CameraStage {
  var _hosts = 0;
  CaptureShow? _current;

  CaptureShow? get current => _current;

  @override
  void open(CaptureShow show) {
    if (_hosts == 0) {
      throw const PhoneUnavailable(
        Obstacle.needsScreen,
        'The app has to be open to use the camera.',
      );
    }
    if (_current != null) {
      throw const PhoneUnavailable(Obstacle.busy, 'The camera is in use.');
    }
    _current = show;
    notifyListeners();
  }

  @override
  void close(CaptureShow show) {
    if (!identical(_current, show)) return;
    _current = null;
    notifyListeners();
  }

  void attach() => _hosts++;

  /// Without a window nobody sees the camera, so it ends.
  void detach() {
    _hosts--;
    if (_hosts == 0) _current?.onStop();
  }
}
