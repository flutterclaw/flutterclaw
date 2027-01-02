import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../kernel/kernel.dart';
import 'answer_seam.dart';
import 'feed.dart';
import 'silence.dart';
import 'texts.dart';

final Logger _log = Logger('fc.engine.model');

/// What a model call came to. [text] and [reasoning] are what was shown of this
/// call.
sealed class CallResult {
  const CallResult(this.text, this.reasoning, {String? came})
    : came = came ?? text;

  final String text;
  final String reasoning;

  /// What the model wrote. It is another text than [text] only where an
  /// [AnswerSeam] was in between.
  final String came;
}

final class CallDone extends CallResult {
  const CallDone(super.text, super.reasoning, this.answer, {super.came});

  final LlmCompleted answer;
}

final class CallFailed extends CallResult {
  const CallFailed(super.text, super.reasoning, this.error, {super.came});

  final LlmException error;
}

/// The token of the request was cancelled.
final class CallCut extends CallResult {
  const CallCut(super.text, super.reasoning, {super.came});
}

/// Runs one request and shows what comes in.
final class ModelCall {
  ModelCall(
    this._kernel,
    this._feed, {
    this.before = '',
    bool wasCut = false,
    this.silence = SilenceRule.exact,
    this.onModelChanged,
    this.onAnswer,
    Stream<LlmEvent> Function(LlmRequest request)? generate,
  }) : _seam = wasCut && before.isNotEmpty ? AnswerSeam(before) : null,
       _gate = SilenceGate(silence, before: before),
       _generate = generate ?? _kernel.llm.generate;

  final Kernel _kernel;
  final TurnFeed _feed;
  final Stream<LlmEvent> Function(LlmRequest request) _generate;

  /// The text that was shown already and that this call goes on with.
  final String before;

  /// How an answer without anything to say is known.
  final SilenceRule silence;

  /// Set when the connection broke in the middle of [before].
  final AnswerSeam? _seam;
  final SilenceGate _gate;

  /// Told before the other model says anything.
  final void Function(LlmModelChanged change)? onModelChanged;

  /// Told when a model begins to answer.
  final void Function(ModelRef model)? onAnswer;

  final StringBuffer _text = StringBuffer();

  /// Everything the model wrote.
  final StringBuffer _came = StringBuffer();
  final StringBuffer _reasoning = StringBuffer();

  /// What is left of [_came] behind the seam, also what [_gate] holds back.
  final StringBuffer _joined = StringBuffer();

  /// Every event can make a listener stop the call. Nothing may be shown after
  /// that, because the result does not contain it.
  bool _isOver = false;

  /// Never throws. Returns within the same turn of the event loop in which the
  /// token of [request] is cancelled, whatever the provider does.
  Future<CallResult> run(LlmRequest request) {
    if (request.cancel.isCancelled) return Future.value(const CallCut('', ''));
    final result = Completer<CallResult>();
    StreamSubscription<LlmEvent>? events;
    late final void Function() removeListener;
    void finish(CallResult Function() build) {
      if (result.isCompleted) return;
      final value = build();
      // Building it can show the last text, and somebody who sees that can stop
      // the call.
      if (result.isCompleted) return;
      _isOver = true;
      result.complete(value);
      removeListener();
      // A generator that waits for something else ends its cancellation late or
      // never, and there is nothing to learn from it.
      events?.cancel().ignore();
    }

    removeListener = request.cancel.onCancel(
      // What is still held back only repeats the text so far.
      (_) => finish(
        () =>
            CallCut('$_text', '$_reasoning', came: _text.isEmpty ? '' : _wrote),
      ),
    );
    try {
      events = _generate(request).listen(
        (event) {
          if (result.isCompleted) return;
          if (event is LlmCompleted) {
            finish(() => _done(event));
          } else {
            _show(event);
          }
        },
        onError: (Object error, StackTrace stack) =>
            finish(() => _failed(error, stack)),
        onDone: () => finish(
          () => _failed(
            const LlmException(
              LlmFailure.incompleteResponse,
              'The answer ended before it was complete.',
            ),
            StackTrace.current,
          ),
        ),
        cancelOnError: true,
      );
    } on Object catch (error, stack) {
      finish(() => _failed(error, stack));
    }
    return result.future;
  }

  void _show(LlmEvent event) {
    switch (event) {
      case TextDelta(:final text):
        _feed.clearWaiting();
        _say(text);
      case ReasoningDelta(:final text):
        _feed.clearWaiting();
        _think(text);
      case ToolCallStarted(:final name):
        _feed
          ..clearWaiting()
          ..drafted(name);
      case LlmRetrying(:final wait, :final error):
        _kernel.host.status.isOnline
            ? _feed.status(
                switch (error.failure) {
                  LlmFailure.rateLimit ||
                  LlmFailure.upstreamRateLimit => 'limited',
                  _ => 'retrying',
                },
                wait.inSeconds < 1
                    ? _kernel.say('Trying again')
                    : _kernel.say('Trying again in {length}', {
                        'length': _kernel.say.length(wait),
                      }),
                until: _kernel.clock.now().add(wait),
              )
            : _feed.status(
                'waiting_network',
                _kernel.say('Waiting for the network'),
              );
      case LlmModelChanged(:final to):
        onModelChanged?.call(event);
        _feed.status(
          'fallback',
          _kernel.say('Continuing with {model}', {'model': to.model}),
        );
      case LlmStarted(:final model):
        onAnswer?.call(model);
        // The provider answers, though its first word can take long.
        _feed.clearWaiting();
      case LlmCompleted():
        break;
    }
  }

  void _say(String delta) {
    if (_isOver) return;
    _came.write(delta);
    _join(_seam?.add(delta) ?? delta);
  }

  void _join(String text) {
    _joined.write(text);
    _write(_gate.add(text));
  }

  void _write(String text) {
    if (_isOver || text.isEmpty) return;
    _text.write(text);
    _feed.text(text);
  }

  void _think(String text) {
    if (_isOver) return;
    _reasoning.write(text);
    _feed.reasoning(text);
  }

  CallDone _done(LlmCompleted event) {
    _feed.clearWaiting();
    // What was streamed counts more than the summary of the provider. Text that
    // was not streamed is shown now, once it is clear that it is no silence.
    final summary = event.message.text;
    final came = '$_came';
    if (summary.startsWith(came)) {
      final rest = summary.substring(came.length);
      _came.write(rest);
      _joined.write(_seam?.add(rest) ?? rest);
    }
    _joined.write(_seam?.end() ?? '');
    final said = '$_joined';
    final heard = readSilence('$before$said', silence);
    if (heard.isSilent) {
      // Beside the sign there may be words, which the history keeps.
      final isBare = before.isEmpty && heard.text.isEmpty;
      return CallDone(
        isBare ? silentReply : said,
        _readReasoning(event),
        event,
      );
    }
    final text = switch (heard.text) {
      final whole when whole.startsWith(before) => whole.substring(
        before.length,
      ),
      // Nothing but the sign came after what was shown.
      final whole when before.startsWith(whole) => '',
      _ => said,
    };
    final shown = '$_text';
    if (text.startsWith(shown)) _write(text.substring(shown.length));
    return CallDone('$_text', _readReasoning(event), event, came: _wrote);
  }

  String _readReasoning(LlmCompleted event) {
    if (_reasoning.isEmpty && event.reasoning.isNotEmpty) {
      _think(event.reasoning);
    }
    return '$_reasoning';
  }

  CallFailed _failed(Object error, StackTrace stack) {
    _join(_seam?.end() ?? '');
    _write(_gate.cut());
    if (error is LlmException) {
      return CallFailed('$_text', '$_reasoning', error, came: _wrote);
    }
    _log.severe('The model client failed unexpectedly', error, stack);
    return CallFailed(
      '$_text',
      '$_reasoning',
      LlmException(
        LlmFailure.unknown,
        'The connection to the model failed (${error.runtimeType}).',
      ),
      came: _wrote,
    );
  }

  /// See [CallResult.came].
  String? get _wrote => _seam == null ? null : '$_came';
}
