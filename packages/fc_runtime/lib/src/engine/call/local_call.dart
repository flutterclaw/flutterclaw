import 'dart:async';
import 'dart:typed_data';

import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../../api/event.dart';
import '../../api/interaction.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/voice_call.dart';
import '../../kernel/kernel.dart';
import '../parts.dart';
import '../turn.dart';
import 'call_exchange.dart';
import 'call_records.dart';

final Logger _log = Logger('fc.engine.call');

/// A call in a session.
///
/// It hears what the open connection says and makes prompts of it: once the
/// model begins to answer, the words of the user are admitted like any message,
/// and the turn they start gets its answers from here. The sound does not wait
/// for that. Tools do, so none runs before the question is stored.
final class LocalCall implements VoiceCall {
  LocalCall(
    this._kernel,
    this._live, {
    required this.id,
    required this._sessionId,
    required this._by,
    required this._onEnd,
  }) {
    _events = StreamController(onCancel: end);
    _said = _live.events.listen(_onEvent, onError: _finish, onDone: _finish);
    _runtime = _kernel.events.stream.listen(_onRuntime);
    _lastWord = _kernel.clock.elapsed();
    _watchPatience(_kernel.turns.timings.callPatience);
    if (_isAsking) _onAsking();
  }

  final Kernel _kernel;
  final LiveSession _live;
  @override
  final String id;
  final String _sessionId;
  final Principal _by;
  final void Function() _onEnd;

  late final CallRecords _records = CallRecords(_kernel);
  late final StreamController<CallEvent> _events;
  late final StreamSubscription<LiveEvent> _said;
  late final StreamSubscription<RuntimeEvent> _runtime;

  /// Questions the model has not finished answering, oldest first.
  final List<CallExchange> _open = [];

  /// By the id of their prompt, until their turn is over.
  final Map<String, CallExchange> _submitted = {};
  final Map<String, CallExchange> _running = {};

  /// Questions so far.
  int _count = 0;

  /// What was heard since the last answer began.
  String _heard = '';

  /// The rest of an answer that nobody wants to hear.
  bool _isHushed = false;
  bool _isWaitingForOwner = false;
  bool _isOver = false;
  late Duration _lastWord;
  Timer? _patience;

  /// The session of the call, which can go on under another id.
  String get sessionId => _kernel.store.sessions.resolve(_sessionId);

  @override
  ModelRef get model => _live.model;

  @override
  Stream<CallEvent> get events => _events.stream;

  void _tell(CallEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  // The person.

  @override
  void hear(Uint8List pcm) {
    if (!_isOver && !_isWaitingForOwner) _live.hear(pcm);
  }

  @override
  void mute() => _live.stopHearing();

  @override
  void hush() {
    if (_isOver) return;
    _tell(const CallHushed());
    final exchange = _open.firstOrNull;
    if (exchange == null) return;
    _isHushed = true;
    // Anything new makes the model stop, and it should know why.
    _live.tell('[The user cut you short.]', wantsAnswer: false);
    _cutShort(exchange);
  }

  // The model.

  void _onEvent(LiveEvent event) {
    if (_isOver) return;
    if (event is! LiveSound) _lastWord = _kernel.clock.elapsed();
    switch (event) {
      case LiveSound(:final pcm):
        if (_isHushed) return;
        _answering();
        _tell(CallSound(pcm));
      case LiveHeard(:final text):
        _onHeard(text);
      case LiveSaid(:final text):
        if (_isHushed) return;
        final exchange = _answering()..speak(text);
        _tell(CallSaid(exchange.number, exchange.allSaid));
      case LiveCalls(:final calls, :final usage, :final costUsd):
        _book(usage, costUsd);
        _isHushed = false;
        final exchange = _answering()..callTools(calls);
        _submit(exchange);
        _tell(const CallStep(CallPhase.working));
      case LiveInterrupted(:final usage, :final costUsd):
        _book(usage, costUsd);
        _tell(const CallHushed());
        _isHushed = false;
        if (_open.firstOrNull case final exchange?) _cutShort(exchange);
      case LiveAnswered(:final usage, :final costUsd):
        _book(usage, costUsd);
        _isHushed = false;
        // What it said before it called tools is no answer yet.
        if (_open.firstOrNull case final exchange? when !exchange.isWorking) {
          _close(exchange);
        }
      case LiveLost():
        _tell(const CallHushed());
        _tell(const CallStep(CallPhase.reconnecting));
        _isHushed = false;
      case LiveBack():
        _onBack();
    }
  }

  void _onHeard(String text) {
    _isHushed = false;
    final exchange = _open.firstOrNull;
    if (exchange == null || !exchange.isSpoken) {
      _heard += text;
      _tell(CallHeard(_count + 1, _heard.trim()));
      return;
    }
    // The words of a question come in while it is answered already.
    exchange.heard += text;
    _revise(exchange);
    _tell(CallHeard(exchange.number, exchange.heard.trim()));
  }

  /// The question that is being answered. What was heard becomes one.
  CallExchange _answering() {
    if (_open.firstOrNull case final exchange?) {
      if (exchange.heard.trim().isNotEmpty) _submit(exchange);
      return exchange;
    }
    final exchange = CallExchange(
      ++_count,
      call: _live,
      inWriting: _kernel.llm.generate,
      silenceLimit: _kernel.turns.timings.callSilence,
      heard: _heard,
    );
    _heard = '';
    _open.add(exchange);
    if (exchange.heard.trim().isNotEmpty) _submit(exchange);
    return exchange;
  }

  void _close(CallExchange exchange) {
    _open.remove(exchange);
    // A noise that was not worth an answer is no message.
    if (exchange.heard.trim().isEmpty &&
        exchange.said.trim().isEmpty &&
        !exchange.isSubmitted) {
      return;
    }
    _submit(exchange);
    exchange.finish();
  }

  /// Somebody spoke. An answer ends where it was, and tools are stopped.
  void _cutShort(CallExchange exchange) {
    final calls = exchange.openCalls;
    _close(exchange);
    if (calls.isNotEmpty) unawaited(_stop(exchange, calls.keys.toSet()));
  }

  Future<void> _stop(CallExchange exchange, Set<String> calls) async {
    final turn = exchange.turn;
    if (turn == null || turn.isOver) return;
    try {
      await _kernel.turns.interrupt(
        turn.sessionId,
        generation: turn.claim.admission.generation,
        holdQueue: false,
        reason: StopReason.newMessage,
      );
      if (_isOver) return;
      // The model has forgotten that it called them, but not everything they
      // did can be undone.
      _live.answer(_records.resultsOf(turn, calls));
    } on Object catch (error, stack) {
      _log.warning('A turn of a call did not stop', error, stack);
    }
  }

  void _onBack() {
    _tell(CallStep(_phase));
    final exchange = _open.firstOrNull;
    if (exchange == null || exchange.isWorking) return;
    if (exchange.said.isNotEmpty) return _close(exchange);
    final question = exchange.isSpoken ? exchange.heard : _heard;
    if (question.trim().isEmpty) return;
    _live.tell(
      '[The connection was cut before you answered this. Answer it now.]\n'
      '${question.trim()}',
    );
  }

  void _book(LlmUsage usage, double? costUsd) =>
      _records.book(sessionId, _live.model, usage, costUsd);

  // Messages.

  /// Admits what was said, once.
  void _submit(CallExchange exchange) {
    if (exchange.isSubmitted || !exchange.isSpoken) return;
    exchange.isSubmitted = true;
    final prompt = 'call:$id:${exchange.number}';
    _submitted[prompt] = exchange;
    unawaited(
      _kernel.prompts
          .submit(
            PromptSubmission(
              sessionId: _sessionId,
              submissionId: prompt,
              text: _records.questionOf(exchange.heard),
            ),
            by: _by,
          )
          .then<void>((_) {})
          .onError<Object>((error, stack) {
            _log.severe('What was said is not stored', error, stack);
            _finish(error);
          }),
    );
  }

  void _revise(CallExchange exchange) => switch (exchange.turn) {
    final turn? => _records.revise(turn, exchange.heard),
    null => _submit(exchange),
  };

  /// Gives [turn] its part in the call. Null when it has none and is answered
  /// in writing: messages with files, and those of others.
  CallExchange? join(Turn turn) {
    if (_isOver) return null;
    final prompt = turn.prompt;
    var exchange = _submitted.remove(prompt.submissionId);
    if (exchange == null) {
      final isTrusted = turn.by.isOwner || turn.by.surface == Surface.client;
      if (!isTrusted || prompt.attachments.isNotEmpty) return null;
      exchange = CallExchange(
        ++_count,
        call: _live,
        inWriting: _kernel.llm.generate,
        silenceLimit: _kernel.turns.timings.callSilence,
        written: prompt.text,
      );
      _open.add(exchange);
    }
    exchange.turn = turn;
    _running[turn.turnId] = exchange;
    return exchange;
  }

  // The runtime.

  void _onRuntime(RuntimeEvent event) {
    if (_isOver) return;
    switch (event) {
      case TurnStarted(:final turnId):
        // Words that came in between.
        if (_running[turnId] case final exchange? when exchange.isSpoken) {
          _revise(exchange);
        }
      case PromptOpened() || PromptSettled():
        _onAsking();
      case TurnCompleted() when event.sessionId == sessionId:
        _onTurnEnd(event);
      case _:
        break;
    }
  }

  bool get _isAsking => _kernel.interactions
      .open(sessionId: sessionId)
      .any((prompt) => prompt is ApprovalPrompt);

  CallPhase get _phase => _isWaitingForOwner
      ? CallPhase.asking
      : _open.any((exchange) => exchange.isWorking)
      ? CallPhase.working
      : CallPhase.talking;

  void _onAsking() {
    if (_isAsking == _isWaitingForOwner) return;
    _isWaitingForOwner = !_isWaitingForOwner;
    if (_isWaitingForOwner) _live.stopHearing();
    _tell(CallStep(_phase));
  }

  void _onTurnEnd(TurnCompleted end) {
    final exchange = _running.remove(end.turnId);
    if (exchange == null) return _onWritten(end);
    _open.remove(exchange);
    if (!exchange.isAnswered) {
      // Stopped on the screen, or it failed.
      final calls = exchange.openCalls;
      exchange.finish();
      _isHushed = true;
      _tell(const CallHushed());
      calls.isEmpty
          ? _live.tell('[The user stopped you.]', wantsAnswer: false)
          : _live.answer([
              for (final MapEntry(key: id, value: name) in calls.entries)
                ToolResultPart(
                  callId: id,
                  toolName: name,
                  isError: true,
                  parts: const [TextPart('The user stopped this work.')],
                ),
            ]);
    } else if (exchange.isWritten) {
      _onWritten(end);
    }
    _tell(CallStep(_phase));
  }

  /// Something was written beside the call. Its model should know.
  void _onWritten(TurnCompleted end) {
    if (end.status != TurnStatus.complete || end.text.isEmpty) return;
    _live.tell(
      '[In the meantime you wrote this answer in the chat. The user can read '
      'it there.]\n${end.text}',
      wantsAnswer: false,
    );
  }

  // The end.

  void _watchPatience(Duration rest) {
    _patience = Timer(rest, () {
      final limit = _kernel.turns.timings.callPatience;
      final quiet = _kernel.clock.elapsed() - _lastWord;
      if (quiet < limit) {
        _watchPatience(limit - quiet);
      } else if (_running.isNotEmpty) {
        _watchPatience(limit);
      } else {
        _finish();
      }
    });
  }

  @override
  Future<void> end() async => _finish();

  void _finish([Object? error]) {
    if (_isOver) return;
    _isOver = true;
    _patience?.cancel();
    unawaited(_said.cancel());
    unawaited(_runtime.cancel());
    unawaited(_live.close());
    for (final exchange in _open.toList()) {
      if (exchange.heard.trim().isNotEmpty) _submit(exchange);
      exchange.end();
    }
    for (final exchange in _running.values) {
      exchange.end();
    }
    // Nothing that was said gets lost, also when nobody has answered it.
    _records.keep(sessionId, _heard);
    _onEnd();
    if (error != null) _events.addError(error);
    unawaited(_events.close());
  }
}
