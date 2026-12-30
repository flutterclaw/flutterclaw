import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../error_kind.dart';

final _log = Logger('phone.sound');

/// What the app does with sound. The later ones decide how the sound of the
/// phone is set up while several are true.
enum SoundUse {
  /// Plays music. Other apps stop theirs.
  music,

  /// Plays a recording of a chat. Music waits meanwhile, also that of other apps.
  recording,

  /// Reads something aloud. Other apps go on, more quietly.
  voice,

  /// The user talks with an agent. Other apps stop.
  talk,

  /// The microphone is on. The recognizer sets up the sound by itself.
  hearing,

  /// A model hears the user and speaks, both at once, as on the telephone. Other
  /// apps stop.
  call,
}

enum SoundEvent {
  /// A call, an alarm or another app has taken the sound.
  lost,

  /// The same, but for a moment. On Android the recognizer of the system does
  /// that too when it begins to listen for this app.
  lostBriefly,

  /// The sound is ours again.
  back,

  /// Headphones went away, and sound would come from the speaker now.
  headphonesGone,
}

/// The sound of the phone as the system shares it out among the apps.
abstract interface class SoundSession {
  Stream<SoundEvent> get events;

  /// Sets it up for [use] and takes it. False when the system refuses, such as
  /// during a call.
  Future<bool> take(SoundUse use);

  Future<void> giveBack();

  /// Whether there is a call, as far as that can be known.
  Future<bool> isInCall();

  /// Whether the user has turned the sound of media off, as far as that can be
  /// known.
  Future<bool> isSilent();
}

/// Knows what the app needs sound for, so that one part does not take it away
/// from another. Nothing of it is set up before the first use.
final class SoundDesk {
  SoundDesk(this._open, {this._share});

  final Future<SoundSession> Function() _open;

  /// Tells the silent sound that keeps an iPhone awake what the sound is needed
  /// for. With null it takes over again, and gives the sound back to other apps
  /// before that.
  final Future<void> Function(SoundUse? use)? _share;
  final Mutex _mutex = Mutex();
  final Set<SoundUse> _uses = {};
  final StreamController<SoundEvent> _events = StreamController.broadcast(
    sync: true,
  );
  final LiveValue<bool> _isTalking = LiveValue(false);
  final LiveValue<bool> _hasVoice = LiveValue(false);
  final LiveValue<bool> _isInTalk = LiveValue(false);
  Future<SoundSession>? _session;
  StreamSubscription<SoundEvent>? _subscription;

  bool _isCalling = false;

  /// The end of a call that plays its last tone. Whoever needs the sound next
  /// waits for it.
  Future<void>? endingCall;

  /// What the system has been told last.
  SoundUse? _current;

  /// Emits [SoundEvent.lostBriefly] only as [SoundEvent.lost].
  Stream<SoundEvent> get events => _events.stream;

  /// Whether somebody is heard or the microphone is on, so that music has to wait.
  Live<bool> get isTalking => _isTalking;

  /// Whether the app itself speaks or listens, so that a recording has to wait.
  Live<bool> get hasVoice => _hasVoice;

  /// Whether the user and an agent talk, from the first word to the last.
  Live<bool> get isInTalk => _isInTalk;

  /// Whether the microphone of a [SoundUse.call] is on. Only from then on is it
  /// a talk: the service of Android may not hold a microphone that the user has
  /// not allowed yet.
  set isCalling(bool value) {
    _isCalling = value;
    _update();
  }

  /// False when the system refuses. Even then [release] has to follow.
  Future<bool> take(SoundUse use) {
    _uses.add(use);
    _update();
    return _mutex.run(() => _apply(isForced: use != SoundUse.talk));
  }

  /// For a microphone of our own, while [SoundUse.hearing] is taken. Nobody else
  /// sets up the sound for it.
  Future<void> setUpHearing() => _mutex.run(() async {
    if (!_uses.contains(SoundUse.hearing)) return;
    try {
      final session = await _opened();
      _current = null;
      if (await session.take(SoundUse.hearing)) _current = SoundUse.hearing;
    } on Exception catch (error) {
      _log.warning('setting up the microphone: ${kindOf(error)}');
    }
  });

  Future<void> release(SoundUse use) async {
    if (!_uses.remove(use)) return;
    _update();
    // The recognizer leaves the sound switched off when it ends.
    await _mutex.run(() => _apply(isForced: use == SoundUse.hearing));
  }

  Future<bool> isInCall() async {
    await endingCall;
    if (_uses.contains(SoundUse.call)) return true;
    try {
      return await (await _opened()).isInCall();
    } on Exception catch (error) {
      _log.warning('looking for a call: ${kindOf(error)}');
      return false;
    }
  }

  Future<bool> isSilent() async {
    try {
      return await (await _opened()).isSilent();
    } on Exception catch (error) {
      _log.warning('looking for the volume: ${kindOf(error)}');
      return false;
    }
  }

  Future<void> close() async {
    _uses.clear();
    _isCalling = false;
    _update();
    if (_session != null) await _mutex.run(() => _apply(isForced: false));
    await _subscription?.cancel();
    await _events.close();
    _isTalking.close();
    _hasVoice.close();
    _isInTalk.close();
  }

  Future<bool> _apply({required bool isForced}) async {
    final use = SoundUse.values.lastWhereOrNull(_uses.contains);
    if (_share case final share?) {
      try {
        await share(use);
      } on Exception catch (error) {
        _log.warning('telling the silent sound: ${error.runtimeType}');
      }
      if (use == null) {
        _current = null;
        return true;
      }
    }
    // What is read aloud during a call goes the way of the call.
    final isFree = use != null && use != SoundUse.call;
    if (use == _current && !(isForced && isFree)) return true;
    try {
      final session = await _opened();
      // A change would stop the recognizer.
      if (use == SoundUse.hearing) return true;
      _current = null;
      if (use == null) {
        await session.giveBack();
        return true;
      }
      final isOurs = await session.take(use);
      if (isOurs) _current = use;
      return isOurs;
    } on Exception catch (error) {
      _log.warning('setting up the sound: ${kindOf(error)}');
      return false;
    }
  }

  Future<SoundSession> _opened() async {
    final opening = _session ??= _open();
    try {
      final session = await opening;
      _subscription ??= session.events.listen(_onEvent);
      return session;
    } on Exception {
      _session = null;
      rethrow;
    }
  }

  Future<void> _onEvent(SoundEvent event) async {
    if (event == SoundEvent.lostBriefly) {
      if (_uses.contains(SoundUse.hearing) && !await isInCall()) return;
      if (!_events.isClosed) _events.add(SoundEvent.lost);
      return;
    }
    if (event == SoundEvent.lost) _current = null;
    if (!_events.isClosed) _events.add(event);
  }

  void _update() {
    _isTalking.value = _uses.any((use) => use != SoundUse.music);
    _hasVoice.value = _uses.any((use) => use.index > SoundUse.recording.index);
    _isInTalk.value = _isCalling || _uses.contains(SoundUse.talk);
  }
}

extension on List<SoundUse> {
  SoundUse? lastWhereOrNull(bool Function(SoundUse) test) =>
      reversed.where(test).firstOrNull;
}
