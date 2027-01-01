import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue, Trouble;
import 'package:flutter/widgets.dart';
import 'package:flutterclaw/app/services/built_in_ai.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/app/services/nearby_machines.dart';
import 'package:flutterclaw/app/services/notices.dart';
import 'package:flutterclaw/app/services/open_models.dart';
import 'package:flutterclaw/app/services/outside.dart';
import 'package:flutterclaw/app/services/own_recognition.dart';
import 'package:flutterclaw/app/services/recordings.dart';
import 'package:flutterclaw/app/services/server_watch.dart';
import 'package:flutterclaw/app/services/speech.dart';

final class FakeNotices implements Notices {
  @override
  final LiveValue<NoticePermission> permission = LiveValue(
    NoticePermission.granted,
  );

  /// What the user answers.
  NoticePermission answer = NoticePermission.granted;
  final Set<NoticeSubject> off = {};
  final List<String> calls = [];

  @override
  Future<NoticePermission> ask() async {
    calls.add('ask');
    return permission.value = answer;
  }

  @override
  Future<bool> isOff(NoticeSubject topic) async => off.contains(topic);

  @override
  void openSystemSettings() => calls.add('system settings');

  bool? isAboveAllowed;

  @override
  Future<bool?> mayShowAbove() async => isAboveAllowed;

  @override
  void openAboveSettings() => calls.add('above settings');
}

/// A phone without an AI of its own, until a test gives it one.
final class FakeBuiltInAi implements BuiltInAi {
  @override
  final LiveValue<PhoneModelState?> model = LiveValue(null);

  @override
  final LiveValue<BuiltInDownload?> download = LiveValue(null);
  final List<String> calls = [];

  /// What the next look finds.
  PhoneModelReadiness? found;
  Completer<void> downloaded = Completer();

  void has(PhoneModelReadiness readiness, {bool isApple = false}) =>
      model.value = PhoneModelState(
        id: isApple ? 'apple-intelligence' : 'gemini-nano',
        name: isApple ? 'Apple Intelligence' : 'Gemini Nano',
        readiness: readiness,
        contextWindow: 4000,
        takesTools: isApple,
      );

  @override
  Future<void> install() async {
    calls.add('install');
    download.value = const BuiltInDownload(0.4);
    try {
      await downloaded.future;
      has(PhoneModelReadiness.ready);
    } finally {
      download.value = null;
    }
  }

  @override
  Future<void> review() async {
    calls.add('review');
    if (found case final found?) {
      has(found, isApple: model.value?.id == 'apple-intelligence');
    }
  }
}

final class FakeLinux implements LinuxHome {
  @override
  final LiveValue<LinuxState> state = LiveValue(
    const LinuxMissing(downloadBytes: 4 << 20),
  );
  final List<String> calls = [];

  @override
  Future<void> install() async {
    calls.add('install');
    state.value = const LinuxInstalling(0.4);
  }

  @override
  void cancelInstall() {
    calls.add('cancel');
    state.value = const LinuxMissing(downloadBytes: 4 << 20);
  }

  @override
  Future<void> remove() async {
    calls.add('remove');
    state.value = const LinuxMissing(downloadBytes: 4 << 20);
  }
}

/// The models that can be downloaded, as a test wants them.
final class FakeOpenModels implements OpenModels {
  @override
  final LiveValue<List<OpenModelView>> all = LiveValue(const []);
  final List<String> calls = [];

  static const Map<String, (String, String, int)> _known = {
    'qwen3.5-4b': ('Qwen3.5 4B', 'Alibaba', 2399256576),
    'qwen3.5-2b': ('Qwen3.5 2B', 'Alibaba', 2012420592),
    'gemma-4-e2b': ('Gemma 4 E2B', 'Google', 2481831936),
  };

  /// All of them, missing where [states] says nothing.
  void has([Map<String, OpenModelState> states = const {}]) => all.value = [
    for (final MapEntry(key: id, value: (name, maker, bytes)) in _known.entries)
      OpenModelView(
        id: id,
        name: name,
        maker: maker,
        bytes: bytes,
        state: states[id] ?? const OpenModelMissing(),
      ),
  ];

  @override
  Future<void> fetch(String id) async {
    calls.add('fetch $id');
    has({id: const OpenModelLoading(0.4)});
  }

  @override
  void pause(String id) {
    calls.add('pause $id');
    has({id: const OpenModelMissing(done: 0.4)});
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete $id');
    has();
  }

  @override
  Future<OpenModelPace> measure(String id) async => const OpenModelPace(
    loading: Duration(milliseconds: 1200),
    first: Duration(milliseconds: 430),
    tokensPerSecond: 40.2,
  );
}

final class FakeOwnRecognition implements OwnRecognition {
  @override
  final LiveValue<OwnRecognitionState> state = LiveValue(
    const OwnRecognitionOff(32 * 1000 * 1000),
  );
  final List<String> calls = [];

  @override
  Future<void> turnOn() async {
    calls.add('on');
    state.value = const OwnRecognitionLoading(0.4);
  }

  @override
  Future<void> turnOff() async {
    calls.add('off');
    state.value = const OwnRecognitionOff(32 * 1000 * 1000);
  }
}

final class FakeSpeech implements Speech {
  SpeechObstacle? obstacle;

  /// What [listen] throws that nobody expects.
  Error? failure;
  FakeListening? listening;
  final List<String> said = [];
  final List<CallTone> tones = [];

  /// Completes what is being read. Null reads in no time.
  Completer<void>? reading;

  /// Completes when the microphone goes on. Null takes no time.
  Completer<void>? starting;

  /// The microphone is on.
  bool get isListening => !(listening?._done.isCompleted ?? true);

  /// How often the microphone was turned on.
  int listenings = 0;

  @override
  bool isInTalk = false;

  final StreamController<SpeechBreak> _breaks = StreamController.broadcast(
    sync: true,
  );

  @override
  Stream<SpeechBreak> get breaks => _breaks.stream;

  /// Something takes the sound away, such as a call.
  Future<void> interrupt(SpeechBreak reason) async {
    _breaks.add(reason);
    await listening?.finish();
    await hush();
  }

  @override
  final LiveValue<bool> isSpeaking = LiveValue(false);

  @override
  final ValueNotifier<double> voiceLevel = ValueNotifier(0);

  @override
  Future<Listening> listen({
    Duration? endsAfterPause,
    bool opensCall = false,
  }) async {
    if (starting case final starting?) await starting.future;
    if (obstacle case final obstacle?) throw SpeechUnavailable(obstacle);
    if (failure case final failure?) throw failure;
    if (opensCall) tones.add(CallTone.begun);
    listenings++;
    return listening = FakeListening();
  }

  @override
  Future<void> closeCall() async => tones.add(CallTone.ended);

  @override
  Future<void> say(String text) async {
    said.add(text);
    isSpeaking.value = true;
    final before = _before;
    final hush = _hushes;
    final mine = _before = Completer<void>();
    if (before != null) await before.future;
    if (hush == _hushes) await reading?.future;
    mine.complete();
    if (_before != mine) return;
    _before = null;
    isSpeaking.value = false;
  }

  /// The last thing that is being read or waits for that.
  Completer<void>? _before;
  int _hushes = 0;

  @override
  Future<void> hush() async {
    _hushes++;
    if (reading case final reading? when !reading.isCompleted) {
      reading.complete();
    }
    isSpeaking.value = false;
  }

  /// What the phone can recognize.
  List<String> recognized = const ['de-DE', 'en-US', 'es-ES'];

  @override
  Future<List<String>> languages() async => recognized;

  bool? canWriteDown;

  @override
  Future<bool?> writesDown() async => canWriteDown;

  List<Voice> installed = const [
    Voice(id: 'v1', name: 'Samantha', language: 'en-US'),
    Voice(id: 'v2', name: 'Daniel', language: 'en-GB'),
  ];

  @override
  Future<List<Voice>> voices() async => installed;
}

final class FakeListening implements Listening {
  final _done = Completer<String>();

  @override
  final LiveValue<String> text = LiveValue('');

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  Future<String> get done => _done.future;

  @override
  SpeechObstacle? obstacle;

  /// The system ends it, such as when the network is gone.
  void fail(SpeechObstacle reason) {
    obstacle = reason;
    _done.complete(text.value);
  }

  @override
  Future<void> finish() async {
    if (!_done.isCompleted) _done.complete(text.value);
  }

  @override
  Future<void> cancel() async {
    if (!_done.isCompleted) _done.complete('');
  }
}

final class FakeRecordings implements Recordings {
  @override
  final LiveValue<Playing?> now = LiveValue(null);

  /// What the screens asked for, in words.
  final List<String> calls = [];
  final Map<String, Duration> places = {};
  final Map<String, Duration> lengths = {};
  Exception? nextTrouble;

  @override
  Future<void> play(ChatFile file) async {
    calls.add('play ${file.id}');
    if (nextTrouble case final trouble?) {
      nextTrouble = null;
      throw trouble;
    }
    now.value = Playing(file.id, PlayState.playing);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    if (now.value case final playing?) {
      now.value = Playing(playing.fileId, PlayState.paused);
    }
  }

  @override
  Future<void> seek(ChatFile file, Duration place) async {
    calls.add('seek ${file.id} ${place.inSeconds}');
    places[file.id] = place;
  }

  @override
  Duration placeOf(ChatFile file) => places[file.id] ?? Duration.zero;

  @override
  Duration? lengthOf(ChatFile file) => lengths[file.id] ?? file.duration;

  @override
  Future<void> stop() async {
    calls.add('stop');
    now.value = null;
  }
}

final class FakeServerWatch implements ServerWatch {
  @override
  final LiveValue<bool> isServed = LiveValue(true);

  @override
  void start() => isServed.value = true;

  @override
  final LiveValue<PhoneCondition> condition = LiveValue((
    isOnline: true,
    isCharging: true,
    battery: 80,
    isHot: false,
  ));

  /// Changes what [condition] tells.
  void now({bool? isOnline, bool? isCharging, int? battery, bool? isHot}) {
    final before = condition.value;
    condition.value = (
      isOnline: isOnline ?? before.isOnline,
      isCharging: isCharging ?? before.isCharging,
      battery: battery ?? before.battery,
      isHot: isHot ?? before.isHot,
    );
  }

  @override
  DateTime? lastPulseAt;

  final Map<String, List<LinkGap>> gaps = {};

  @override
  List<LinkGap> gapsOf(String channelId) => gaps[channelId] ?? const [];

  /// The addresses that were asked.
  final List<Uri> asked = [];
  bool answers = true;

  @override
  Future<bool> answersAt(Uri address) async {
    asked.add(address);
    return answers;
  }
}

final class FakeOutside implements Outside {
  /// What the screens asked for, in words.
  final List<String> calls = [];

  /// What the user chooses next. Empty when they change their mind.
  List<ChatFile> chosen = const [];

  /// Pictures and files that the user has copied.
  List<ChatFile> onClipboard = const [];

  /// Thrown by the next call.
  Trouble? nextTrouble;

  /// Whether an app for an address is there.
  bool canOpen = true;

  /// Set while a scanner is on the screen; a test calls it with what the camera
  /// reads.
  ValueChanged<String>? onCode;
  ScannerObstacle? obstacle;

  /// Until then the user is in the other app.
  Future<void>? delay;

  Future<void> _check(String call) async {
    calls.add(call);
    final trouble = nextTrouble;
    nextTrouble = null;
    if (delay case final delay?) await delay;
    if (trouble != null) throw trouble;
  }

  @override
  Future<void> browse(Uri page) => _check('browse $page');

  @override
  Future<void> closeBrowser() async => calls.add('close browser');

  @override
  Future<bool> open(Uri address) async {
    await _check('open $address');
    return canOpen;
  }

  @override
  Future<void> openSystemSettings() => _check('system settings');

  /// What the system does to the app in the background.
  bool? isFree = true;

  /// Until then the phone has not said it.
  Future<void>? answer;

  @override
  Future<bool?> isFreeInBackground() async {
    if (answer case final answer?) await answer;
    return isFree;
  }

  @override
  Future<void> askForBackground() => _check('background');

  bool isScreenKeptOn = false;

  @override
  Future<void> keepScreenOn({required bool isOn}) async =>
      isScreenKeptOn = isOn;

  bool isScreenDimmed = false;

  @override
  Future<void> dimScreen({required bool isOn}) async => isScreenDimmed = isOn;

  ServiceRun? service;

  @override
  Future<ServiceRun?> serviceRun() async => service;

  UnwantedStop? unwantedStop;

  @override
  Future<UnwantedStop?> lastUnwantedStop() async => unwantedStop;

  /// The chat for which the user was asked last.
  ChatRef? picturesFor;
  LostPictures? lost;

  @override
  Future<LostPictures?> lostPictures() async => lost;

  @override
  Future<List<ChatFile>> pickPhotos({
    bool several = true,
    ChatRef? chat,
  }) async {
    picturesFor = chat;
    await _check('pick photos');
    return chosen;
  }

  @override
  Future<ChatFile?> takePicture({ChatRef? chat}) async {
    picturesFor = chat;
    await _check('take picture');
    return chosen.firstOrNull;
  }

  @override
  Future<List<ChatFile>> pickFiles({bool several = true}) async {
    await _check('pick files');
    return chosen;
  }

  @override
  Future<bool> canPasteFiles() async => onClipboard.isNotEmpty;

  @override
  Future<List<ChatFile>> pasteFiles() async {
    await _check('paste files');
    return onClipboard;
  }

  /// The last secret that was copied. It is not among [calls].
  String? copiedSecret;

  @override
  Future<void> copySecret(String text) async {
    await _check('copy a secret');
    copiedSecret = text;
  }

  @override
  Future<void> share({
    String? text,
    List<ChatFile> files = const [],
    BuildContext? from,
  }) => _check(['share', ?text, for (final file in files) file.name].join(' '));

  @override
  Future<bool> save(ChatFile file) async {
    await _check('save ${file.name}');
    return true;
  }

  @override
  Widget scanner({
    required ValueChanged<String> onCode,
    required ValueChanged<ScannerObstacle> onObstacle,
  }) {
    this.onCode = onCode;
    return _FakeScanner(obstacle: obstacle, onObstacle: onObstacle);
  }
}

class _FakeScanner extends StatefulWidget {
  const _FakeScanner({required this.obstacle, required this.onObstacle});

  final ScannerObstacle? obstacle;
  final ValueChanged<ScannerObstacle> onObstacle;

  @override
  State<_FakeScanner> createState() => _FakeScannerState();
}

class _FakeScannerState extends State<_FakeScanner> {
  @override
  void initState() {
    super.initState();
    if (widget.obstacle case final obstacle?) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onObstacle(obstacle),
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF26323A), child: SizedBox.expand());
}

/// Finds what a test puts there.
final class FakeNearby implements NearbyMachines {
  @override
  final LiveValue<List<NearbyMachine>> found = LiveValue(const []);

  /// How many look around at the moment.
  int looking = 0;

  @override
  void Function() look() {
    looking++;
    return () => looking--;
  }
}
