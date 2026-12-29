import 'dart:async';
import 'dart:collection';

import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import '../error_kind.dart';
import 'voice_engine.dart';
import 'voice_pulse.dart';

final _log = Logger('phone.voice');

enum SpokenEnd {
  finished,

  /// The user or something else wanted silence.
  stopped,
}

/// Everything the phone reads aloud goes through here, so that two texts are
/// never read at the same time.
final class VoiceBox implements VoiceListener {
  VoiceBox(
    this._engine, {
    required this._before,
    required this._after,
    VoicePulse? pulse,
    this._timers = Timer.new,
  }) : pulse = pulse ?? VoicePulse() {
    _engine.listener = this;
  }

  final VoiceEngine _engine;

  /// Takes the sound. False when that is not possible now.
  final Future<bool> Function() _before;
  final void Function() _after;
  final Timer Function(Duration, void Function()) _timers;
  final VoicePulse pulse;

  /// The system gets one part ahead, so that it does not stop in between.
  static const int _ahead = 2;

  /// A voice that has to be fetched from the network can take a while.
  static const Duration _patience = Duration(seconds: 15);

  final Queue<_Job> _jobs = Queue();
  final Queue<_Part> _given = Queue();
  final LiveValue<bool> _isSpeaking = LiveValue(false);

  /// Counts up whenever everything given to the system is void.
  int _run = 0;
  bool _isFeeding = false;
  bool _isHeld = false;
  bool _isOpen = false;
  bool _hasStarted = false;
  Timer? _watch;

  Live<bool> get isSpeaking => _isSpeaking;

  /// Reads [parts] after everything else. While the box is [isHeld] they wait.
  ///
  /// Throws a [SpeechUnavailable].
  Future<SpokenEnd> say(
    List<String> parts,
    VoiceChoice choice, {
    CancelToken? cancel,
  }) {
    if (parts.isEmpty) return Future.value(SpokenEnd.finished);
    final job = _Job(parts, choice);
    _jobs.add(job);
    final remove = cancel?.onCancel((_) => unawaited(_drop(job)));
    unawaited(_feed());
    return job.end.future.whenComplete(() => remove?.call());
  }

  /// Keeps silent until it is set back. What is being read is not stopped.
  bool get isHeld => _isHeld;
  set isHeld(bool value) {
    _isHeld = value;
    if (!value) unawaited(_feed());
  }

  Future<void> stop() async {
    if (_jobs.isEmpty) return;
    final jobs = _jobs.toList();
    _jobs.clear();
    final silence = _void();
    for (final job in jobs) {
      job.finish(SpokenEnd.stopped);
    }
    _settle();
    await silence;
  }

  Future<void> close() async {
    await stop();
    _engine.listener = null;
    _isSpeaking.close();
    pulse.dispose();
  }

  Future<void> _drop(_Job job) async {
    if (!_jobs.remove(job)) return;
    final wasGiven = _given.any((part) => part.job == job);
    job.finish(SpokenEnd.stopped);
    if (wasGiven) {
      for (final part in _given) {
        part.job.next--;
      }
      await _void();
    }
    await _feed();
  }

  /// Forgets what the system has, and makes it stop.
  Future<void> _void() async {
    _run++;
    _given.clear();
    _hasStarted = false;
    _watch?.cancel();
    _watch = null;
    pulse.stop();
    if (!_isOpen) return;
    try {
      await _engine.stop();
    } on Exception catch (error) {
      _log.warning('stopping the voice: ${kindOf(error)}');
    }
  }

  Future<void> _feed() async {
    if (_isFeeding) return;
    _isFeeding = true;
    try {
      while (!_isHeld && _given.length < _ahead) {
        final part = _nextPart();
        if (part == null) break;
        final run = _run;
        if (!_isOpen) {
          _isOpen = true;
          _isSpeaking.value = true;
          final isAllowed = await _before();
          if (!isAllowed) {
            _isOpen = false;
            _after();
            if (run == _run) {
              _fail(part.job, const SpeechUnavailable(SpeechObstacle.busy));
            }
            continue;
          }
          if (run != _run) continue;
          if (_isHeld || !_jobs.contains(part.job)) continue;
        }
        part.job.next++;
        _given.add(part);
        if (_given.length == 1) _expect(part);
        try {
          await _engine.add(part.text, part.job.choice);
        } on SpeechUnavailable catch (error) {
          if (run == _run) await _give(part.job, error);
        } on Exception catch (error) {
          _log.warning('reading aloud: ${kindOf(error)}');
          if (run == _run) {
            await _give(
              part.job,
              const SpeechUnavailable(SpeechObstacle.unsupported),
            );
          }
        }
      }
    } finally {
      _isFeeding = false;
    }
    _settle();
  }

  _Part? _nextPart() {
    for (final job in _jobs) {
      if (job.next < job.parts.length) return _Part(job, job.parts[job.next]);
    }
    return null;
  }

  @override
  void onStart() {
    if (_given.isEmpty) return;
    _hasStarted = true;
    pulse.start();
    _expect(_given.first);
  }

  @override
  void onWord(int length) {
    if (!_hasStarted) return;
    pulse.word(length);
    _expect(_given.first);
  }

  @override
  void onEnd() {
    // One that has not begun cannot have ended: it was stopped before.
    if (!_hasStarted) return;
    _hasStarted = false;
    final job = _given.removeFirst().job;
    if (_given.isEmpty) {
      _watch?.cancel();
      pulse.stop();
    } else {
      _expect(_given.first);
    }
    if (job.next == job.parts.length &&
        !_given.any((part) => part.job == job)) {
      _jobs.remove(job);
      job.finish(SpokenEnd.finished);
    }
    unawaited(_feed());
  }

  @override
  void onFail(SpeechObstacle obstacle) => unawaited(_giveUp(obstacle));

  Future<void> _giveUp(SpeechObstacle obstacle) async {
    if (_given.isEmpty) return;
    await _give(_given.first.job, SpeechUnavailable(obstacle));
    await _feed();
  }

  /// Gives [job] up. The others are read all the same.
  Future<void> _give(_Job job, SpeechUnavailable error) async {
    for (final part in _given) {
      part.job.next--;
    }
    _fail(job, error);
    await _void();
  }

  void _fail(_Job job, SpeechUnavailable error) {
    _jobs.remove(job);
    job.fail(error);
  }

  /// A voice that hangs would otherwise keep everything after it waiting.
  void _expect(_Part part) {
    _watch?.cancel();
    final longest = _patience + Duration(milliseconds: part.text.length * 250);
    _watch = _timers(
      _hasStarted ? longest : _patience,
      () => unawaited(_giveUp(SpeechObstacle.unsupported)),
    );
  }

  void _settle() {
    if (_jobs.isNotEmpty || _isFeeding) return;
    if (_isOpen) {
      _isOpen = false;
      _after();
    }
    _isSpeaking.value = false;
  }
}

final class _Job {
  _Job(this.parts, this.choice);

  final List<String> parts;
  final VoiceChoice choice;
  final Completer<SpokenEnd> end = Completer();
  int next = 0;

  void finish(SpokenEnd how) {
    if (!end.isCompleted) end.complete(how);
  }

  void fail(SpeechUnavailable error) {
    if (!end.isCompleted) end.completeError(error);
  }
}

final class _Part {
  const _Part(this.job, this.text);

  final _Job job;
  final String text;
}
