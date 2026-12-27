import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../model/error.dart';
import '../model/event.dart';
import '../model/request.dart';
import 'generation.dart';
import 'router_core.dart';

final Logger _log = Logger('fc.llm.router');

/// Runs [request] once somebody listens.
///
/// The stream ends with one [LlmCompleted] or one [LlmException]. Cancelling
/// the request, the subscription or [closed] ends it at once and closes the
/// connection.
Stream<LlmEvent> answerStream(
  RouterCore core,
  LlmRequest request,
  CancelToken closed,
) => _Answer(core, request, closed)._events.stream;

final class _Answer {
  _Answer(this._core, this._request, this._closed);

  final RouterCore _core;
  final LlmRequest _request;
  final CancelToken _closed;

  /// Everything this answer starts hangs on it.
  final CancelToken _work = CancelToken();
  final List<void Function()> _watches = [];
  late final StreamController<LlmEvent> _events = StreamController(
    onListen: _start,
    onCancel: _stop,
  );
  late final Generation _generation = Generation(_core, _request, _add, _work);

  void _add(LlmEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _start() {
    for (final token in [_request.cancel, _closed]) {
      if (_events.isClosed) return;
      _watches.add(token.onCancel((reason) => _fail(_cancelled(reason))));
    }
    if (!_events.isClosed) unawaited(_run());
  }

  Future<void> _run() async {
    try {
      await _generation.run();
      _stop();
    } on LlmException catch (error) {
      _fail(error);
    } on CancelledException catch (error) {
      _fail(_cancelled(error.reason));
    } on Object catch (error, stack) {
      _log.severe('Unexpected failure', redactSecrets('$error'), stack);
      _fail(
        LlmException(
          LlmFailure.unknown,
          'Something went wrong while preparing the request.',
          partialText: _generation.shownText,
        ),
      );
    }
  }

  LlmException _cancelled(String? reason) => LlmException(
    LlmFailure.cancelled,
    reason == null ? 'Cancelled.' : 'Cancelled: $reason',
    partialText: _generation.shownText,
  );

  void _fail(LlmException error) {
    if (_events.isClosed) return;
    _events.addError(error);
    _stop();
  }

  void _stop() {
    for (final stopWatching in _watches) {
      stopWatching();
    }
    _watches.clear();
    _work.cancel();
    if (!_events.isClosed) unawaited(_events.close());
  }
}
