import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart' show Clock, SystemClock;
import 'package:fc_native/fc_native.dart'
    show
        Native,
        NativeSettingsPage,
        NativeSoundUse,
        NoticeAgent,
        ScreenBarLabels;
import 'package:fc_phone/fc_phone.dart' show Phone;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../app/services/call_line.dart';
import '../../app/services/outside.dart';
import '../../app/services/own_recognition.dart';
import '../../app/services/recordings.dart';
import '../../app/services/speech.dart';
import '../../app/state/preferences.dart';
import '../../device/camera/temp_files.dart';
import '../../device/outside/browser_sheet.dart';
import '../../device/outside/file_picking.dart';
import '../../device/outside/phone_outside.dart';
import '../../device/outside/picture_note.dart';
import '../../device/outside/share_sheet.dart';
import '../../device/phone_on_device.dart';
import '../../device/speech/call_tones.dart';
import '../../device/speech/phone_line.dart';
import '../../device/speech/phone_recordings.dart';
import '../../device/speech/phone_speech.dart';
import '../../device/speech/recognizer.dart';
import '../../device/speech/sound.dart';
import '../../device/speech/sound_session.dart';
import '../../device/speech/system_voice.dart';
import '../../device/speech/tinyasr/model_store.dart';
import '../../device/speech/tinyasr/packs.dart';
import '../../device/speech/tinyasr/tiny_asr.dart';
import '../../device/speech/tinyasr/tiny_recognizer.dart';
import '../../device/speech/voice_engine.dart';
import '../../device/web/kept_sign_ins.dart';
import '../../device/web/old_sign_ins.dart';
import '../../features/settings/voice_preferences.dart';
import '../../host/notices/notice_center.dart' show NoticeCenter;
import '../../host/secrets/phone_secrets.dart';
import '../../words/words.dart';
import '../app_paths.dart';

/// Everything that reaches the phone through plugins, for the pages and for the
/// agents. Of most of it a phone has only one, so there is one for the app.
final class PhoneParts {
  const PhoneParts({
    required this.phone,
    required this.speech,
    required this.ownRecognition,
    required this.line,
    required this.recordings,
    required this.outside,
    required this.files,
    required this.isInTalk,
    this.transcribe,
    this.wrap = _asItIs,
    this.settle = _settled,
    this.close = _nothing,
  });

  final Phone phone;
  final Speech speech;
  final OwnRecognition ownRecognition;
  final CallLine line;
  final Recordings recordings;
  final Outside outside;

  /// Where files wait that nobody has claimed yet.
  final TemporaryFiles files;

  /// Whether the user and an agent talk.
  final Live<bool> isInTalk;

  /// Writes down what is said in a file with [ownRecognition]. Null when the
  /// system has to.
  final OwnTranscriber? transcribe;

  /// Lies around all pages. Agents take pictures there.
  final TransitionBuilder wrap;

  /// Takes over what version 1 had saved for the browser of its agents. It can
  /// wait until the agents work. Returns whether nothing of it is left.
  final Future<bool> Function() settle;
  final Future<void> Function() close;

  static Widget _asItIs(BuildContext context, Widget? child) => child!;
  static Future<void> _nothing() async {}
  static Future<bool> _settled() async => true;
}

/// What the phone has to know about the app.
final class PhoneSetting {
  const PhoneSetting({
    required this.preferences,
    required this.navigator,
    required this.isLocked,
    required this.showsContent,
    required this.agentOf,
    required this.words,
    required this.mayWakeScreen,
    required this.explainScreen,
  });

  final Preferences preferences;

  /// Shows the pages that agents hand to the user. Null without a window.
  final NavigatorState? Function() navigator;

  /// Whether the user sees the door of the app and not its pages.
  final bool Function() isLocked;

  /// Whether a locked phone may show what agents say.
  final bool Function() showsContent;

  /// How the agent with a name looks in a notification.
  final NoticeAgent? Function(String name) agentOf;
  final Words Function() words;

  /// Whether an agent may switch on the screen for an errand in other apps.
  final bool Function() mayWakeScreen;

  /// Shows the page that says what an agent does in other apps, and has the way
  /// to the switch.
  final void Function() explainScreen;
}

typedef PhoneMaker = Future<PhoneParts> Function(PhoneSetting setting);

/// The saved sign-ins of the browser of the agents.
KeptSignIns keptSignIns(AppPaths paths, PhoneSecrets secrets, Clock clock) =>
    KeptSignIns(
      directory: paths.signIns,
      keys: secrets,
      old: OldSignIns(
        directory: Directory(p.join(paths.oldVersion, OldSignIns.folder)),
        done: File(p.join(paths.signIns.path, 'version_1_done')),
        keys: secrets,
      ),
      clock: clock,
    );

/// The phone this app runs on.
PhoneMaker realPhone({
  required Native native,
  required AppPaths paths,
  required PhoneSecrets secrets,
  required bool isAndroid,
  Clock clock = const SystemClock(),
}) => (setting) async {
  final sound = SoundDesk(
    () => PluginSoundSession.open(isAndroid: isAndroid),
    share: isAndroid
        ? null
        : (use) => native.system.setSoundUse(switch (use) {
            null => NativeSoundUse.none,
            SoundUse.call => NativeSoundUse.call,
            _ => NativeSoundUse.app,
          }),
  );
  final voice = VoicePreferences(setting.preferences);
  VoiceChoice choice() => VoiceChoice(
    language:
        voice.language.value ??
        WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag(),
    voiceId: voice.voiceId.value,
    speed: voice.speed,
  );
  final tiny = TinyAsr(
    ear: native.ear,
    store: ModelStore(paths.tinyAsr),
    isOn: voice.usesTinyAsr,
    language: () => choice().language,
    languageChanges: voice.language.changes,
    temporary: paths.temporary,
  );
  final files = TemporaryFiles(
    base: () async => Directory(paths.temporary),
    clock: clock,
  );
  final speech = PhoneSpeech(
    voice: SystemVoice(
      native.voice,
      nameOf: (number) => setting.words().bootVoice(number),
    ),
    recognizer: ChosenRecognizer(
      system: SystemRecognizer(isAndroid: isAndroid),
      tiny: tiny,
      line: native.line,
      sound: sound,
    ),
    sound: sound,
    choice: choice,
    languages: () async => [
      ...(await native.hearing.languages()).all,
      // One that the system does not know can be chosen too, and downloaded.
      if (tiny.state.value.isOn) ...tinyAsrLanguages,
    ],
    offline: () async {
      final system = (await native.hearing.languages()).offline;
      return tiny.isReady ? [...?system, ...tiny.languages] : system;
    },
    keepAwake: ({required isOn}) => native.system.setKeepAwake(isOn),
    play: TonePlayer(files: files).play,
    clock: clock,
  );
  final line = PhoneLine(
    native: native.line,
    sound: sound,
    silence: speech.silence,
    keepAwake: ({required isOn}) => native.system.setKeepAwake(isOn),
    clock: clock,
  );
  final recordings = PhoneRecordings(
    sound: sound,
    files: files,
    speed: setting.preferences.playSpeed,
    silence: speech.silence,
    playable: native.hearing.playable,
  );
  final sheet = ShareSheet(files: files);
  final signIns = keptSignIns(paths, secrets, clock);
  final pickers = PluginPickers();
  final phone = await PhoneOnDevice.create(
    directory: Directory(paths.support),
    signIns: signIns,
    navigator: setting.navigator,
    isLocked: setting.isLocked,
    speech: speech,
    sound: sound,
    files: files,
    sheet: sheet,
    pickers: pickers,
    showsContent: setting.showsContent,
    agentOf: setting.agentOf,
    hiddenText: (agent) => setting.words().noticeNews(agent),
    screenLabels: () {
      final words = setting.words();
      return ScreenBarLabels(
        stop: words.chatStop,
        goOn: words.askScreenGoOn,
        paused: words.askScreenPaused,
        asking: words.askScreenWaits,
      );
    },
    mayWakeScreen: setting.mayWakeScreen,
    explainScreen: setting.explainScreen,
    soundLabels: () {
      final words = setting.words();
      return (
        topic: words.phoneSound,
        play: words.chatPlay,
        pause: words.chatPause,
        stop: words.chatStop,
        back: words.phoneSoundBack,
        forward: words.phoneSoundForward,
      );
    },
    native: native,
    clock: clock,
  );
  final preferences = setting.preferences;
  final reworded = [
    // What the phone keeps for later holds its texts already.
    for (final changes in [
      preferences.flag(NoticeCenter.contentSetting, or: true).changes,
      preferences.language.changes,
    ])
      changes.listen((_) => phone.plannedNotices.renew().ignore()),
  ];
  return PhoneParts(
    phone: phone,
    speech: speech,
    ownRecognition: tiny,
    transcribe: tiny.transcribe,
    line: line,
    recordings: recordings,
    outside: PhoneOutside(
      files: files,
      sheet: sheet,
      openSettings: () => native.system.openSettings(NativeSettingsPage.app),
      // An iPhone holds every app back alike, so there is nothing to free it from.
      limits: isAndroid ? native.system.backgroundLimits : null,
      askForBackground: native.system.askForBatteryExemption,
      lastExit: native.system.lastExit,
      serviceRun: native.system.serviceRun,
      canPaste: native.system.hasClipboardFiles,
      pasted: native.system.clipboardFiles,
      copySecret: (text) => native.system.copyText(text, isSecret: true),
      keepAwake: ({required isOn}) => native.system.setKeepAwake(isOn),
      dim: ({required isOn}) => native.system.setScreenDimmed(isOn),
      browser: PluginBrowserSheet(),
      pickers: pickers,
      note: isAndroid ? PictureNote(setting.preferences) : null,
    ),
    files: files,
    isInTalk: sound.isInTalk,
    wrap: (context, child) => phone.wrap(context, child!),
    settle: signIns.settle,
    close: () async {
      for (final subscription in reworded) {
        await subscription.cancel();
      }
      await phone.close();
      await recordings.close();
      await line.close();
      await speech.close();
      await tiny.close();
      await sound.close();
    },
  );
};
