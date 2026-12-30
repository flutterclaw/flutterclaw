import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:logging/logging.dart';

import '../../app/services/call_line.dart';
import '../../app/services/speech.dart';
import '../../local/this_phone.dart' hide Live;
import 'talk_state.dart';
import 'turn.dart';

final Logger _log = Logger('app.talk');

/// A conversation in which a model itself hears the user and speaks, so that
/// both can take the word at any time.
final class LiveTalk implements Talking {
  /// Takes over [chat] and closes it at the end.
  LiveTalk({
    required this._calls,
    required this._line,
    required this._speech,
    required this._chat,
    required this._words,
    required this._agentId,
    required this._chatId,
    required this._open,
    required this._language,
    required this._onUnavailable,
  }) : _turn = Turn(_chat);

  final VoiceCalls _calls;
  final CallLine _line;
  final Speech _speech;
  final TalkWords _words;
  final String _agentId;
  final ChatHandle Function(String chatId) _open;

  /// What the user mostly speaks.
  final String Function() _language;

  /// There is no call, because of a trouble or because no account can hold it.
  final void Function(LiveTalk talk, Trouble? trouble) _onUnavailable;

  static const int _mostLines = 12;

  ChatHandle _chat;
  String _chatId;
  Turn _turn;

  final LiveValue<TalkState> _state = LiveValue(const TalkState(isLive: true));
  final List<StreamSubscription<Object?>> _ofChat = [];
  final List<StreamSubscription<Object?>> _ofCall = [];

  /// What is shown while there is no call.
  TalkPhase _idle = const Starting();
  PhoneCall? _call;
  OpenLine? _sound;
  CallPhase _step = CallPhase.talking;

  /// Counts up with every beginning and end, so that a call which took long to
  /// begin knows that nobody waits for it.
  int _run = 0;

  final List<TalkLine> _before = [];

  /// What was heard and said, by the number of the question.
  final Map<int, ({String heard, String said})> _exchanges = {};

  /// The last thing the user had said in the chat when they began to speak.
  String? _lastBefore;
  bool _isMuted = false;
  bool _isAway = false;
  bool _isClosed = false;

  /// The last request the user was called for.
  String? _calledFor;

  @override
  Live<TalkState> get state => _state;

  @override
  ChatHandle get chat => _chat;

  @override
  bool get goesOnUnseen => _call != null || _idle is Starting;

  void start() {
    _follow();
    unawaited(_begin());
  }

  void _follow() {
    _chat.isVisible = true;
    _ofChat
      ..add(_chat.timeline.changes.listen((_) => _look()))
      ..add(_chat.details.changes.listen((_) => _look()));
  }

  Future<void> _begin() async {
    final run = ++_run;
    _idle = const Starting();
    _show();
    final ref = _chat.details.value.ref;
    if (ref != null) _chatId = ref.chatId;
    OpenLine? line;
    try {
      if (!await _calls.canCall(agentId: _agentId, chatId: _chatId)) {
        return _giveUp(run, null);
      }
      if (run != _run) return;
      line = await _line.open();
      if (run != _run) return await line.close();
      _sound = line;
      unawaited(line.broken.then((reason) => _onBroken(run, reason)));
      final call = await _calls.start(
        agentId: _agentId,
        chatId: _chatId,
        language: _language(),
      );
      if (run != _run) return await call.end();
      _onBegun(call, line);
    } on SpeechUnavailable catch (error) {
      if (error.obstacle == SpeechObstacle.unsupported) {
        return _giveUp(run, null);
      }
      if (run == _run) _rest(Blocked(error.obstacle));
    } on Trouble catch (trouble) {
      _giveUp(run, trouble);
    } on Object catch (error, stack) {
      _log.warning('A call did not begin', error, stack);
      // Not yet the one that [_hangUp] closes, when it failed early.
      if (line != _sound) unawaited(line?.close());
      if (run == _run) _rest(const Blocked(SpeechObstacle.busy));
    }
  }

  void _giveUp(int run, Trouble? trouble) {
    if (run != _run) return;
    _hangUp();
    _onUnavailable(this, trouble);
  }

  void _onBegun(PhoneCall call, OpenLine line) {
    _call = call;
    _step = CallPhase.talking;
    if (!_isAway) line.ring(CallTone.begun);
    if (call.chatId != _chatId) _moveTo(call.chatId);
    _ofCall
      ..add(
        call.events.listen(
          _onEvent,
          onError: (Object _) => _onEnd(TalkRest.dropped),
          onDone: () => _onEnd(TalkRest.quiet),
        ),
      )
      ..add(line.heard.listen(call.hear))
      ..add(line.isPlaying.changes.listen((_) => _show()));
    _hear();
    _look();
  }

  /// The chat did not exist before the call.
  void _moveTo(String chatId) {
    _leaveChat();
    _chatId = chatId;
    _chat = _open(chatId);
    _turn = Turn(_chat);
    _follow();
  }

  void _leaveChat() {
    for (final subscription in _ofChat) {
      unawaited(subscription.cancel());
    }
    _ofChat.clear();
    _chat.close();
  }

  // The other end.

  void _onEvent(CallEvent event) {
    switch (event) {
      case CallSound(:final pcm):
        if (!_isAway) _sound?.play(pcm);
        return;
      case CallHushed():
        _sound?.hush();
      case CallHeard(:final question, :final text):
        if (!_exchanges.containsKey(question)) _lastBefore = _lastWritten?.id;
        final said = _exchanges[question]?.said ?? '';
        _exchanges[question] = (heard: text, said: said);
      case CallSaid(:final question, :final text):
        final heard = _exchanges[question]?.heard ?? '';
        _exchanges[question] = (heard: heard, said: text);
      case CallStep(:final phase):
        _step = phase;
    }
    _look();
  }

  void _onEnd(TalkRest reason) {
    if (_call == null) return;
    _rest(Resting(reason));
    if (reason == TalkRest.dropped && !_isAway) {
      unawaited(_tell(_words.rest(reason)));
    }
  }

  void _onBroken(int run, SpeechBreak reason) {
    if (run != _run) return;
    _rest(
      Resting(switch (reason) {
        SpeechBreak.interrupted => TalkRest.interrupted,
        SpeechBreak.headphonesGone => TalkRest.headphonesGone,
      }),
    );
  }

  /// There is no call until the user taps.
  void _rest(TalkPhase phase) {
    _hangUp();
    _idle = phase;
    _show();
  }

  void _hangUp() {
    _run++;
    for (final subscription in _ofCall) {
      unawaited(subscription.cancel());
    }
    _ofCall.clear();
    if (_call != null && !_isAway) _sound?.ring(CallTone.ended);
    unawaited(_call?.end());
    unawaited(_sound?.close());
    _call = _sound = null;
    _before
      ..clear()
      ..addAll(_state.value.lines);
    _exchanges.clear();
  }

  // The user.

  @override
  void tap() {
    if (_isClosed || _isAway) return;
    if (_call == null) {
      if (_idle is! Starting) unawaited(_begin());
    } else if (_sound!.isPlaying.value) {
      _interrupt();
    } else if (_isMuted) {
      mute(isMuted: false);
    }
  }

  void _interrupt() {
    _sound?.hush();
    _call?.hush();
  }

  @override
  void mute({required bool isMuted}) {
    if (_isMuted == isMuted || _isClosed) return;
    _isMuted = isMuted;
    _hear();
    _show();
  }

  /// Opens the ear, or closes it.
  void _hear() {
    final isDeaf = _isMuted || _isAway;
    _sound?.isMuted = isDeaf;
    if (isDeaf) _call?.mute();
  }

  /// A call takes no pictures.
  @override
  void addFile(ChatFile file) {}

  /// The agent tells its model.
  @override
  void wrote(String messageId, String text) {}

  /// A call never asks before it takes what was said.
  @override
  void agree() {}

  @override
  void away() {
    if (_isAway || _isClosed) return;
    _isAway = true;
    if (_sound?.isPlaying.value ?? false) _interrupt();
    unawaited(_speech.hush());
    _hear();
    _show();
  }

  @override
  void back() {
    if (!_isAway || _isClosed) return;
    _isAway = false;
    _hear();
    // The user may have been in the settings to allow the microphone.
    if (_idle is Blocked && _call == null) unawaited(_begin());
    _look();
  }

  @override
  void close() {
    if (_isClosed) return;
    _hangUp();
    _isClosed = true;
    unawaited(_speech.hush());
    _leaveChat();
    _state.close();
  }

  // What is shown.

  /// Something changed in the chat or in the call.
  void _look() {
    if (_isClosed) return;
    if (_turn.ask case final ask?
        when _step == CallPhase.asking && !_isAway && ask.id != _calledFor) {
      _calledFor = ask.id;
      unawaited(_tell(_words.needsYou));
    }
    _show();
  }

  /// For somebody who does not look at the screen. A yes that is spoken counts
  /// for nothing.
  Future<void> _tell(String text) async {
    try {
      await _speech.say(text);
    } on Exception {
      // It is on the screen as well.
    }
  }

  TalkPhase get _phase {
    final sound = _sound;
    if (_call == null || sound == null) return _idle;
    return switch (_step) {
      CallPhase.reconnecting => const Starting(),
      CallPhase.asking => Thinking(_turn.lastStep),
      _ when sound.isPlaying.value => Speaking(sound.playedLevel),
      CallPhase.working => Thinking(_turn.lastStep),
      CallPhase.talking => Hearing(_isMuted ? null : sound.heardLevel),
    };
  }

  List<TalkLine> get _lines {
    final lines = [
      ..._before,
      for (final question in _exchanges.keys.toList()..sort())
        if (_exchanges[question] case (:final heard, :final said)?) ...[
          if (heard.isNotEmpty) TalkLine(heard, isUser: true),
          if (said.isNotEmpty) TalkLine(said, isUser: false),
        ],
    ];
    return lines.length > _mostLines
        ? lines.sublist(lines.length - _mostLines)
        : lines;
  }

  UserMessage? get _lastWritten =>
      _chat.timeline.value.items.whereType<UserMessage>().lastOrNull;

  /// The agent writes the words of the user into the chat when its model begins to
  /// answer.
  String get _hearing {
    final last = _exchanges.keys.fold<int?>(
      null,
      (last, question) => last == null || question > last ? question : last,
    );
    final exchange = _exchanges[last];
    if (exchange == null || exchange.said.isNotEmpty) return '';
    final heard = exchange.heard;
    final written = _lastWritten;
    final isThere =
        written != null &&
        written.id != _lastBefore &&
        (written.text.startsWith(heard) || heard.startsWith(written.text));
    return isThere ? '' : heard;
  }

  void _show() {
    if (_isClosed) return;
    _state.value = TalkState(
      phase: _phase,
      lines: _lines,
      hearing: _hearing,
      isMuted: _isMuted,
      ask: _turn.ask,
      isLive: true,
    );
  }
}
