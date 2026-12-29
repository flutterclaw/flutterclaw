import 'dart:async';
import 'dart:collection';

import 'package:fc_llm/fc_llm.dart';

import '../texts.dart';
import '../turn.dart';

/// One question and its answer in a call, seen from the turn that carries it.
///
/// The turn asks for answers as it does of any model, with [generate]. What it
/// gets is what the open connection says meanwhile. So everything that a turn
/// does with an answer is the same in a call: tools, permissions, cards, what is
/// stored when, and what happens after a crash.
final class CallExchange {
  CallExchange(
    this.number, {
    required this._call,
    required this._inWriting,
    required this._silenceLimit,
    this.heard = '',
    this._written,
  }) : isSpoken = _written == null;

  /// Counts the questions of a call.
  final int number;

  /// Whether the question was heard. Otherwise it came in writing.
  final bool isSpoken;

  /// Whether the question was admitted.
  bool isSubmitted = false;

  final LiveSession _call;

  /// Answers in writing, after the call has ended.
  final Stream<LlmEvent> Function(LlmRequest request) _inWriting;

  /// How long the model may say nothing before the answer is written instead.
  final Duration _silenceLimit;

  /// What the user said. More words can come while the model answers already.
  String heard;

  /// A message that came in writing and that the model has not been told yet.
  String? _written;

  /// The turn, once it began.
  Turn? turn;

  final StringBuffer _said = StringBuffer();
  final StringBuffer _allSaid = StringBuffer();
  final Queue<LlmEvent> _events = Queue();
  Completer<void>? _news;

  /// Calls the turn has been given and not answered yet, with their tools.
  final Map<String, String> _awaited = {};
  int? _notes;
  bool _isCallOver = false;
  bool _isAnswered = false;
  bool _isWritten = false;

  /// Words since the last call of a tool.
  String get said => '$_said';

  /// Everything that was said to this question.
  String get allSaid => '$_allSaid';

  /// Whether the model has nothing more to add.
  bool get isAnswered => _isAnswered;

  /// Whether the answer was written, because the model of the call had none.
  bool get isWritten => _isWritten;

  /// Whether the connection still gives the answers.
  bool get isLive => !_isCallOver;

  bool get hasOpenCalls => _awaited.isNotEmpty;

  Map<String, String> get openCalls => {..._awaited};

  /// Whether tools run, or will once the turn has begun.
  bool get isWorking =>
      hasOpenCalls || _events.any((event) => event is LlmCompleted);

  // What the call says.

  void speak(String words) {
    if (_isAnswered) return;
    final text = _said.isEmpty ? words.trimLeft() : words;
    if (text.isEmpty) return;
    if (_said.isEmpty && _allSaid.isNotEmpty) _allSaid.write(' ');
    _said.write(text);
    _allSaid.write(text);
    _add(TextDelta(text));
  }

  void callTools(List<ToolCallPart> calls) {
    if (_isAnswered) return;
    for (final (index, call) in calls.indexed) {
      _add(ToolCallStarted(index, call.name));
    }
    _complete(LlmFinish.toolCalls, calls);
  }

  /// The answer is over, complete or cut short. Calls the turn does not know of
  /// yet will not run.
  void finish() {
    if (_isAnswered) return;
    _isAnswered = true;
    for (final event in _events.whereType<LlmCompleted>().toList()) {
      _events.remove(event);
      final rest = said;
      _said
        ..clear()
        ..write(event.message.text)
        ..write(rest);
    }
    // The turn that has open calls is about to be stopped.
    if (!hasOpenCalls) _complete(LlmFinish.stop, const []);
  }

  /// The connection has ended for good.
  void end() {
    _isCallOver = true;
    _wake();
  }

  void _complete(LlmFinish finish, List<ToolCallPart> calls) {
    final text = said;
    _said.clear();
    _add(
      LlmCompleted(
        message: LlmMessage(LlmRole.assistant, [
          if (text.isNotEmpty || calls.isEmpty)
            TextPart(text.trim().isEmpty ? silentReply : text),
          ...calls,
        ]),
        finish: finish,
        // Booked by the call: its tokens say nothing about this conversation.
        usage: LlmUsage.zero,
        model: _call.model,
      ),
    );
  }

  void _add(LlmEvent event) {
    _events.add(event);
    _wake();
  }

  void _wake() {
    final news = _news;
    _news = null;
    news?.complete();
  }

  // What the turn asks.

  /// The next answer. Results of tools in [request] go to the model, and so do
  /// notes of the user. Once the call is over, the answer is written.
  Stream<LlmEvent> generate(LlmRequest request) async* {
    if (!_isCallOver) {
      yield LlmStarted(_call.model);
      _tellNews(request);
      final unlink = request.cancel.onCancel((_) => _wake());
      try {
        var hasSpoken = false;
        while (!request.cancel.isCancelled) {
          if (_events.isNotEmpty) {
            final event = _events.removeFirst();
            // Whoever listens may leave with this event.
            if (event is LlmCompleted) {
              _awaited.addAll({
                for (final call in event.message.toolCalls) call.id: call.name,
              });
            }
            yield event;
            hasSpoken |= event is TextDelta;
            if (event is! LlmCompleted) continue;
            return;
          }
          if (_isCallOver || _isAnswered) break;
          if (await _hasNews() || hasSpoken) continue;
          break;
        }
        if (request.cancel.isCancelled) return;
        if (hasSpoken) {
          _complete(LlmFinish.stop, const []);
          yield _events.removeLast();
          return;
        }
      } finally {
        unlink();
      }
    }
    _isAnswered = true;
    _isWritten = true;
    yield* _inWriting(request);
  }

  /// Waits for the next event. False when it takes too long.
  Future<bool> _hasNews() => (_news ??= Completer()).future
      .then((_) => true)
      .timeout(_silenceLimit, onTimeout: () => false);

  void _tellNews(LlmRequest request) {
    final results = <ToolResultPart>[];
    var notes = 0;
    for (final message in request.messages) {
      switch (message.role) {
        case LlmRole.tool:
          for (final part in message.parts.whereType<ToolResultPart>()) {
            if (_awaited.remove(part.callId) != null) results.add(part);
          }
        case LlmRole.user when message.text.startsWith(steerOpen):
          notes++;
          // Those of earlier turns are part of what it was told at the start.
          if (_notes case final known? when notes > known) {
            _call.tell(message.text);
          }
        case _:
          break;
      }
    }
    if (_written case final text?) {
      _written = null;
      _call.tell(text);
    }
    _notes = notes;
    if (results.isNotEmpty) _call.answer(results);
  }
}
