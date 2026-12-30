import 'dart:async';
import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:flutter/foundation.dart';
import 'package:flutterclaw/app/services/call_line.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'fake_this_phone.dart' show CallLog;

final class FakeCallLine implements CallLine {
  SpeechObstacle? obstacle;

  /// What [open] throws that nobody expects.
  Error? failure;

  /// The lines so far.
  final List<FakeOpenLine> lines = [];

  bool get isOpen => lines.lastOrNull?.isOpen ?? false;

  @override
  Future<OpenLine> open() async {
    if (obstacle case final obstacle?) throw SpeechUnavailable(obstacle);
    if (failure case final failure?) throw failure;
    final line = FakeOpenLine();
    lines.add(line);
    return line;
  }
}

final class FakeOpenLine implements OpenLine {
  final StreamController<Uint8List> _heard = StreamController.broadcast(
    sync: true,
  );
  final Completer<SpeechBreak> _broken = Completer();
  final BytesBuilder played = BytesBuilder();
  final List<CallTone> tones = [];
  int hushes = 0;
  bool isOpen = true;

  @override
  bool isMuted = false;

  /// The microphone hears [pcm].
  void hear(List<int> pcm) => _heard.add(Uint8List.fromList(pcm));

  /// Everything was played.
  void quiet() => isPlaying.value = false;

  void breakDown(SpeechBreak reason) {
    isOpen = false;
    _broken.complete(reason);
  }

  @override
  Stream<Uint8List> get heard => _heard.stream;

  @override
  final ValueNotifier<double> heardLevel = ValueNotifier(0);

  @override
  final ValueNotifier<double> playedLevel = ValueNotifier(0);

  @override
  final LiveValue<bool> isPlaying = LiveValue(false);

  @override
  Future<SpeechBreak> get broken => _broken.future;

  @override
  void play(Uint8List pcm) {
    played.add(pcm);
    isPlaying.value = true;
  }

  @override
  void ring(CallTone tone) => tones.add(tone);

  @override
  void hush() {
    hushes++;
    isPlaying.value = false;
  }

  @override
  Future<void> close() async => isOpen = false;
}

final class FakeVoiceCalls implements VoiceCalls {
  FakeVoiceCalls(this._calls);

  final CallLog _calls;

  /// Whether an account can hold calls.
  bool canHold = false;

  /// What the next call fails with.
  Trouble? trouble;

  /// The calls so far.
  final List<FakePhoneCall> held = [];

  @override
  final LiveValue<CallSetup> setup = LiveValue(const CallSetup());

  @override
  Future<bool> canCall({required String agentId, String? chatId}) async =>
      canHold;

  @override
  Future<PhoneCall> start({
    required String agentId,
    String? chatId,
    String? language,
  }) async {
    if (trouble case final trouble?) {
      this.trouble = null;
      throw trouble;
    }
    final call = FakePhoneCall(chatId, language);
    held.add(call);
    return call;
  }

  @override
  Future<void> choose(CallChoice choice) async {
    await _calls.check('calls by ${choice.id}');
    final CallSetup(:providers, :models, :voices, :voice) = setup.value;
    setup.value = CallSetup(
      chosen: choice,
      providers: providers,
      models: models,
      voices: voices,
      voice: voice,
    );
  }

  @override
  Future<void> chooseModel(String? id) async {
    await _calls.check('call model $id');
    final CallSetup(:chosen, :providers, :models, :voices, :voice) =
        setup.value;
    setup.value = CallSetup(
      chosen: chosen,
      providers: providers,
      models: models,
      model: id,
      voices: voices,
      voice: voice,
    );
  }

  @override
  Future<void> chooseVoice(String? name) async {
    await _calls.check('call voice $name');
    final CallSetup(:chosen, :providers, :models, :model, :voices) =
        setup.value;
    setup.value = CallSetup(
      chosen: chosen,
      providers: providers,
      models: models,
      model: model,
      voices: voices,
      voice: name,
    );
  }
}

/// A call whose other end a test holds.
final class FakePhoneCall implements PhoneCall {
  FakePhoneCall(this.asked, this.language);

  /// The chat it was started in.
  final String? asked;
  final String? language;
  final StreamController<CallEvent> _events = StreamController(sync: true);
  final BytesBuilder heard = BytesBuilder();
  int mutes = 0;
  int hushes = 0;
  bool isOver = false;

  void emit(CallEvent event) => _events.add(event);

  /// The other end hangs up, with [trouble] when something went wrong.
  void finish([Trouble? trouble]) {
    if (trouble != null) _events.addError(trouble);
    unawaited(_events.close());
  }

  @override
  String get chatId =>
      asked == null || asked!.startsWith('new:') ? 'called' : asked!;

  @override
  Stream<CallEvent> get events => _events.stream;

  @override
  void hear(Uint8List pcm) => heard.add(pcm);

  @override
  void mute() => mutes++;

  @override
  void hush() => hushes++;

  @override
  Future<void> end() async => isOver = true;
}
