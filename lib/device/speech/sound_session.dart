import 'dart:async';

import 'package:audio_session/audio_session.dart';

import 'sound.dart';

/// The sound of the phone through the plugin audio_session.
final class PluginSoundSession implements SoundSession {
  PluginSoundSession._(this._session, {required this._isAndroid});

  static Future<PluginSoundSession> open({required bool isAndroid}) async =>
      PluginSoundSession._(await AudioSession.instance, isAndroid: isAndroid);

  final AudioSession _session;
  final bool _isAndroid;

  @override
  late final Stream<SoundEvent> events = _merge();

  Stream<SoundEvent> _merge() {
    final controller = StreamController<SoundEvent>.broadcast(sync: true);
    final subscriptions = <StreamSubscription<Object?>>[];
    controller
      ..onListen = () {
        subscriptions
          ..add(
            _session.interruptionEventStream
                .map(_eventOf)
                .where((event) => event != null)
                .listen((event) => controller.add(event!)),
          )
          ..add(
            _session.becomingNoisyEventStream.listen(
              (_) => controller.add(SoundEvent.headphonesGone),
            ),
          );
      }
      ..onCancel = () {
        for (final subscription in subscriptions) {
          unawaited(subscription.cancel());
        }
        subscriptions.clear();
      };
    return controller.stream;
  }

  SoundEvent? _eventOf(AudioInterruptionEvent event) => switch (event) {
    AudioInterruptionEvent(type: AudioInterruptionType.duck) => null,
    AudioInterruptionEvent(begin: false) => SoundEvent.back,
    AudioInterruptionEvent(type: AudioInterruptionType.pause) when _isAndroid =>
      SoundEvent.lostBriefly,
    AudioInterruptionEvent() => SoundEvent.lost,
  };

  @override
  Future<bool> take(SoundUse use) async {
    // Android keeps the first request until it is given back, even one that was
    // refused, and answers every other one with yes.
    if (_isAndroid) await _session.setActive(false);
    await _session.configure(configurationFor(use));
    final isOurs = await _session.setActive(true);
    if (!isOurs && _isAndroid) await _session.setActive(false);
    return isOurs;
  }

  @override
  Future<void> giveBack() => _session.setActive(
    false,
    avAudioSessionSetActiveOptions:
        AVAudioSessionSetActiveOptions.notifyOthersOnDeactivation,
  );

  @override
  Future<bool> isInCall() async {
    if (!_isAndroid) return false;
    final mode = await AndroidAudioManager().getMode();
    return mode == AndroidAudioHardwareMode.ringtone ||
        mode == AndroidAudioHardwareMode.inCall ||
        mode == AndroidAudioHardwareMode.inCommunication;
  }

  /// An iPhone plays everything as loud as media. A call of Android has a volume
  /// of its own, which cannot be turned off.
  @override
  Future<bool> isSilent() async =>
      _isAndroid &&
      await AndroidAudioManager().getStreamVolume(AndroidStreamType.music) == 0;
}

AudioSessionConfiguration configurationFor(SoundUse use) => switch (use) {
  SoundUse.music => const AudioSessionConfiguration.music(),
  SoundUse.recording => const AudioSessionConfiguration(
    avAudioSessionCategory: AVAudioSessionCategory.playback,
    avAudioSessionMode: AVAudioSessionMode.spokenAudio,
    androidAudioAttributes: AndroidAudioAttributes(
      contentType: AndroidAudioContentType.speech,
      usage: AndroidAudioUsage.media,
    ),
    // The music of another app goes on afterward.
    androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransient,
    androidWillPauseWhenDucked: true,
  ),
  SoundUse.voice => AudioSessionConfiguration(
    avAudioSessionCategory: AVAudioSessionCategory.playback,
    avAudioSessionCategoryOptions:
        AVAudioSessionCategoryOptions.duckOthers |
        AVAudioSessionCategoryOptions.interruptSpokenAudioAndMixWithOthers,
    avAudioSessionMode: AVAudioSessionMode.spokenAudio,
    androidAudioAttributes: _spoken,
    androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
    androidWillPauseWhenDucked: true,
  ),
  // The same category as the recognizer has, or headphones would switch over
  // every time the user and the agent take turns.
  SoundUse.talk || SoundUse.hearing => AudioSessionConfiguration(
    avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
    avAudioSessionCategoryOptions:
        AVAudioSessionCategoryOptions.defaultToSpeaker |
        AVAudioSessionCategoryOptions.allowBluetooth |
        AVAudioSessionCategoryOptions.allowBluetoothA2dp,
    avAudioSessionMode: AVAudioSessionMode.defaultMode,
    androidAudioAttributes: _spoken,
    androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransient,
    androidWillPauseWhenDucked: true,
  ),
  // The mode for calls takes the voice of the agent out of what is heard.
  SoundUse.call => AudioSessionConfiguration(
    avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
    avAudioSessionCategoryOptions:
        AVAudioSessionCategoryOptions.defaultToSpeaker |
        AVAudioSessionCategoryOptions.allowBluetooth,
    avAudioSessionMode: AVAudioSessionMode.voiceChat,
    androidAudioAttributes: const AndroidAudioAttributes(
      contentType: AndroidAudioContentType.speech,
      usage: AndroidAudioUsage.voiceCommunication,
    ),
    androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransient,
    // A chime in between does not end it.
    androidWillPauseWhenDucked: false,
  ),
};

const _spoken = AndroidAudioAttributes(
  contentType: AndroidAudioContentType.speech,
  usage: AndroidAudioUsage.assistant,
);
