import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../kernel/kernel.dart';
import 'answer_seam.dart';
import 'feed.dart';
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
    String shown = '',
    bool wasCut = false,
    this.onModelChanged,
    Stream<LlmEvent> Function(LlmRequest request)? generate,
  }) : _isContinuation = shown.isNotEmpty,
       _seam = wasCut && shown.isNotEmpty ? AnswerSeam(shown) : null,
       _generate = generate ?? _kernel.llm.generate;

  final Kernel _kernel;
  final TurnFeed _feed;
  final Stream<LlmEvent> Function(LlmRequest request) _generate;

  /// Whether this call goes on with a text that was shown already.
  final bool _isContinuation;

  /// Set when the connection broke in the middle of that text.
  final AnswerSeam? _seam;

  /// Told before the other model says anything.
  final void Function(LlmModelChanged change)? onModelChanged;

  final StringBuffer _text = StringBuffer();
  final StringBuffer _came = StringBuffer();
  final StringBuffer _reasoning = StringBuffer();

  /// The beginning of an answer that may turn out to be [silentReply], which
  /// nobody should see flash up.
  String _held = '';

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
        () => CallCut(
          '$_text',
          '$_reasoning',
          came: _text.isEmpty ? '' : '$_came',
        ),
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
      case LlmStarted():
        // The provider answers, though its first word can take long.
        _feed.clearWaiting();
      case LlmCompleted():
        break;
    }
  }

  void _say(String delta) {
    if (_isOver) return;
    _came.write(delta);
    if (_seam case final seam?) {
      _write(seam.add(delta));
    } else if (_text.isEmpty && !_isContinuation) {
      _held += delta;
      final start = _held.trimLeft();
      if (silentReply.startsWith(start.trimRight())) return;
      _write(_held);
      _held = '';
    } else {
      _write(delta);
    }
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
    final whole = event.message.text;
    if (_held.trim() == silentReply || whole.trim() == silentReply) {
      return CallDone(silentReply, _readReasoning(event), event);
    }
    if (_held.isNotEmpty) _write(_held);
    // Text that was shown is never taken back, so it counts more than the
    // summary of the provider. Text that was not streamed is shown now.
    final came = '$_came';
    if (whole.length > came.length && whole.startsWith(came)) {
      final rest = whole.substring(came.length);
      _came.write(rest);
      _write(_seam?.add(rest) ?? rest);
    }
    _write(_seam?.end() ?? '');
    return CallDone('$_text', _readReasoning(event), event, came: '$_came');
  }

  String _readReasoning(LlmCompleted event) {
    if (_reasoning.isEmpty && event.reasoning.isNotEmpty) {
      _think(event.reasoning);
    }
    return '$_reasoning';
  }

  CallFailed _failed(Object error, StackTrace stack) {
    _write(_seam?.end() ?? '');
    if (error is LlmException) {
      return CallFailed('$_text', '$_reasoning', error, came: '$_came');
    }
    _log.severe('The model client failed unexpectedly', error, stack);
    return CallFailed(
      '$_text',
      '$_reasoning',
      LlmException(
        LlmFailure.unknown,
        'The connection to the model failed (${error.runtimeType}).',
      ),
      came: '$_came',
    );
  }
}
