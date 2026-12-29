import 'dart:async';

import 'package:fc_client/fc_client.dart';

import '../../app/services/speech.dart';
import '../../app/state/joined_drafts.dart';
import 'answer_reader.dart';
import 'hearer.dart';
import 'talk_state.dart';
import 'turn.dart';
import 'voice_queue.dart';

export 'talk_state.dart';

/// A conversation by voice: hears, sends, reads the answer aloud while it is
/// being written, and hears again.
final class Talk implements Talking {
  /// Takes over [chat] and closes it at the end.
  Talk({
    required this._speech,
    required this._chat,
    required this._words,
    required this._canSteer,
    Timer Function(Duration, void Function()) timers = Timer.new,
  }) : _turn = Turn(_chat) {
    _voice = VoiceQueue(_speech, onStart: _onSentence, onEmpty: _goOn);
    _reader = AnswerReader(
      words: _words.spoken,
      files: _words.files,
      onSentences: _onAnswer,
    );
    _hearer = Hearer(
      _speech,
      timers: timers,
      onChange: () => _become(Hearing(_hearer.level)),
      onSaid: _send,
      onSilence: _onSilence,
      onObstacle: (obstacle) => _become(Blocked(obstacle)),
    );
  }

  final Speech _speech;
  final ChatHandle _chat;
  final TalkWords _words;

  /// Whether the machine listens while its agent works. Otherwise what is said in
  /// the meantime waits for the end of the turn.
  final bool Function() _canSteer;

  final Turn _turn;
  late final Hearer _hearer;
  late final AnswerReader _reader;
  late final VoiceQueue _voice;

  /// How long the user can think about what to say while the agent has something
  /// to do or to say itself.
  static const Duration shortPatience = Duration(seconds: 5);
  static const int _mostLines = 12;

  final LiveValue<TalkState> _state = LiveValue(const TalkState());
  @override
  Live<TalkState> get state => _state;

  @override
  ChatHandle get chat => _chat;

  @override
  bool get goesOnUnseen => false;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  final List<TalkLine> _lines = [];
  List<ChatFile> _files = const [];
  TalkPhase _phase = const Starting();
  bool _isMuted = false;
  bool _isAway = false;
  bool _isSending = false;

  /// What was said and waits for the agent to stop.
  String _unsent = '';
  bool _isTelling = false;
  bool _isClosed = false;

  /// The last request the user was called for.
  String? _calledFor;

  void start() {
    _chat.isVisible = true;
    _subscriptions
      ..add(_chat.timeline.changes.listen((_) => _look()))
      ..add(
        _chat.details.changes.listen((details) {
          if (details.isRunning) _turn.hasRun = true;
          _look();
        }),
      )
      ..add(_speech.breaks.listen(_onBreak));
    _look();
  }

  @override
  void agree() {
    if (_isClosed || _turn.question == null) return;
    _turn.resend();
    _become(const Starting());
    unawaited(_speech.hush().whenComplete(_goOn));
  }

  /// A tap on the orb: interrupts the agent, says that the user has finished, or
  /// goes on after a rest.
  @override
  void tap() {
    if (_isClosed || _isAway || _isSending) return;
    switch (_phase) {
      case Starting():
        break;
      case Hearing() when _isMuted:
        mute(isMuted: false);
      case Hearing():
        if (_hearer.text.isNotEmpty) _hearer.finish();
      case Speaking():
        _reader.skip();
        unawaited(_voice.clear().whenComplete(_listen));
      case Thinking():
        if (_turn.ask == null) _listen();
      case Resting(:final reason):
        switch (reason) {
          case TalkRest.notSent:
            _turn.resend();
          // A tap goes on without the message. Only [agree] says yes.
          case TalkRest.unreachable || TalkRest.failed || TalkRest.question:
            _turn.settle();
          case TalkRest.quiet ||
              TalkRest.interrupted ||
              TalkRest.headphonesGone ||
              TalkRest.dropped:
        }
        _become(const Starting());
        unawaited(_speech.hush().whenComplete(_goOn));
      case Blocked():
        _become(const Starting());
        _goOn();
    }
  }

  @override
  void mute({required bool isMuted}) {
    if (_isMuted == isMuted || _isClosed) return;
    _isMuted = isMuted;
    if (_phase is! Hearing) return _show();
    _hearer.stop();
    _listen();
  }

  @override
  void addFile(ChatFile file) {
    _files = [..._files, file];
    _show();
  }

  /// It is the next turn, unless the user is in the middle of a sentence.
  @override
  void wrote(String messageId, String text) {
    if (_isClosed) return;
    _addLine(TalkLine(text, isUser: true));
    _turn.begin(messageId);
    _reader.skip();
    unawaited(_voice.clear());
    if (_hearer.text.isEmpty) _hearer.stop();
    if (_phase is Resting) _phase = const Starting();
    _look();
  }

  /// The user looks at something else. Neither hears nor speaks until [back].
  @override
  void away() {
    if (_isAway || _isClosed) return;
    _isAway = true;
    _hearer.stop();
    unawaited(_voice.pause());
    if (_isTelling) unawaited(_speech.hush());
    if (_phase is! Resting && _phase is! Blocked) _phase = const Starting();
    _show();
  }

  @override
  void back() {
    if (!_isAway || _isClosed) return;
    _isAway = false;
    // The user may have been in the settings to allow the microphone.
    if (_phase is Blocked) _phase = const Starting();
    _look();
  }

  /// What was said and not sent becomes the draft.
  @override
  void close() {
    if (_isClosed) return;
    _hearer.stop();
    _isClosed = true;
    _reader.skip();
    unawaited(_voice.clear());
    unawaited(_speech.hush());
    if (_hearer.hasBegun && _isHeld) unawaited(_speech.closeCall());
    _speech.isInTalk = false;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    final heard = _hearer.text;
    if (heard.isNotEmpty || _files.isNotEmpty) {
      _chat.saveDraft(
        _chat.draft.value.followedBy(ChatMessage(text: heard, files: _files)),
      );
    }
    if (!_isSending) _chat.close();
    _state.close();
  }

  /// Whether nothing else has the sound.
  bool get _isHeld => switch (_phase) {
    _ when _isAway => false,
    Blocked() ||
    Resting(reason: TalkRest.interrupted || TalkRest.headphonesGone) => false,
    _ => true,
  };

  // The user speaks.

  void _listen() {
    if (_isClosed || _isAway) return;
    if (_isMuted) return _become(const Hearing());
    unawaited(_hasMore ? _hearer.start(shortPatience) : _hearer.start());
  }

  void _onSilence() {
    if (!_hasMore) return _rest(TalkRest.quiet);
    _phase = const Thinking();
    _goOn();
  }

  Future<void> _send(String text) async {
    _addLine(TalkLine(text, isUser: true));
    _isSending = true;
    _unsent = text;
    _become(const Thinking());
    final message = ChatMessage(text: text, files: _files);
    _files = const [];
    if (_turn.isWriting) {
      // The user cut the agent short, who would otherwise finish what nobody
      // wants to hear.
      try {
        await _chat.stop();
      } on Exception {
        // Then the message has to wait or to steer.
      }
    }
    _reader.skip();
    _isSending = false;
    // Sending empties the draft, but this was not written there.
    final written = _chat.draft.value;
    _turn.begin(
      _chat.send(
        message,
        mode: _canSteer() ? SendMode.now : SendMode.afterThis,
      ),
    );
    _unsent = '';
    if (!written.isEmpty) _chat.saveDraft(written);
    // The conversation has ended in the meantime, but this was said before.
    if (_isClosed) return _chat.close();
    _look();
  }

  // The agent answers.

  /// Something changed in the chat.
  void _look() {
    if (_isClosed) return;
    _reader.look(_turn.items);
    if (_turn.ask case final ask? when ask.id != _calledFor) {
      // What is said now would not answer it.
      if (_hearer.isOn) {
        _hearer.stop();
        _phase = const Thinking();
      }
    }
    if (_phase case Resting(reason: TalkRest.unreachable)
        when !_turn.isWaiting) {
      _phase = const Thinking();
    }
    _goOn();
    _show();
  }

  void _onAnswer(List<String> sentences) {
    _voice.add(sentences);
    if (!_hearer.isOn) {
      _goOn();
    } else if (_hearer.text.isEmpty) {
      // The user has not begun yet, and gets a moment to do so.
      _hearer.wait(shortPatience);
    }
  }

  void _onSentence(String sentence) {
    final last = _lines.lastOrNull;
    if (last == null || last.isUser) {
      _addLine(TalkLine(sentence, isUser: false));
    } else {
      // Chinese and Japanese have no spaces between sentences.
      final glue = last.text.runes.last > 0x2E80 ? '' : ' ';
      _lines.last = TalkLine('${last.text}$glue$sentence', isUser: false);
    }
    _show();
  }

  void _addLine(TalkLine line) {
    _lines.add(line);
    if (_lines.length > _mostLines) _lines.removeAt(0);
  }

  // Who is next.

  /// The agent has something to do or to say, so that the user does not have to
  /// go on.
  bool get _hasMore => !_voice.isEmpty || !_turn.isOver;

  /// Decides who has the word, unless the user has it.
  void _goOn() {
    if (_isClosed || _isAway || _isSending || _hearer.isOn) return;
    if (_phase is Resting || _phase is Blocked) return;
    if (!_voice.isEmpty) {
      _become(const Speaking());
      return _voice.open();
    }
    if (_turn.isWaiting) return _rest(TalkRest.unreachable);
    if (_turn.question != null) return _rest(TalkRest.question);
    if (_turn.isNotSent) return _rest(TalkRest.notSent);
    if (_turn.hasFailed) return _rest(TalkRest.failed);
    final ask = _turn.ask;
    if (ask == null && _turn.isOver) return _listen();
    _become(Thinking(_turn.step));
    if (ask != null && ask.id != _calledFor) {
      _calledFor = ask.id;
      unawaited(_tell(_words.needsYou));
    }
  }

  void _onBreak(SpeechBreak reason) {
    // What is already said on the screen matters more.
    if (_phase is Resting) return;
    _rest(switch (reason) {
      SpeechBreak.interrupted => TalkRest.interrupted,
      SpeechBreak.headphonesGone => TalkRest.headphonesGone,
    });
  }

  void _rest(TalkRest reason) {
    if (_isClosed || _phase is Blocked) return;
    _hearer.stop();
    unawaited(_voice.pause());
    _phase = Resting(reason);
    switch (reason) {
      case TalkRest.unreachable ||
          TalkRest.notSent ||
          TalkRest.question ||
          TalkRest.failed:
        unawaited(_tell(_words.rest(reason)));
      case TalkRest.quiet ||
          TalkRest.interrupted ||
          TalkRest.headphonesGone ||
          TalkRest.dropped:
    }
    _show();
  }

  /// For somebody who does not look at the screen.
  Future<void> _tell(String text) async {
    _isTelling = true;
    try {
      await _speech.say(text);
    } on Exception {
      // It is on the screen as well.
    }
    _isTelling = false;
    _show();
  }

  void _become(TalkPhase phase) {
    _phase = phase;
    _show();
  }

  void _show() {
    if (_isClosed) return;
    _speech.isInTalk = switch (_phase) {
      _ when _isAway => false,
      Resting() || Blocked() => _isTelling,
      Hearing() => !_isMuted,
      Starting() || Thinking() || Speaking() => true,
    };
    final heard = _hearer.text;
    _state.value = TalkState(
      phase: _phase,
      lines: [..._lines, if (heard.isNotEmpty) TalkLine(heard, isUser: true)],
      hearing: _isSending ? _unsent : heard,
      isMuted: _isMuted,
      ask: _turn.ask,
      question: _turn.question,
      fileCount: _files.length,
    );
  }
}
