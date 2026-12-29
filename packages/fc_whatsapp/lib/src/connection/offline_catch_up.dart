import 'dart:async';

import 'package:logging/logging.dart';

import '../wire/node.dart';

final Logger _log = Logger('fc.whatsapp.offline');

/// Fetches what waited at the server while there was no connection.
///
/// The server gives a batch each time it is asked, and holds back everything that
/// is new until all of it was fetched. The next batch is only asked for once the
/// last one is dealt with, so that a phone that was off for a week does not have to
/// keep a thousand messages in its memory.
final class OfflineCatchUp {
  /// [ask] sends a stanza, and [handled] completes when everything that arrived is
  /// dealt with. [stop] has to be called with the end of the connection.
  OfflineCatchUp({required this._ask, required this._handled});

  static const batch = 100;

  /// How long nothing may come before a batch counts as complete.
  static const pause = Duration(milliseconds: 100);

  final void Function(WaNode stanza) _ask;
  final Future<void> Function() _handled;
  final Completer<void> _done = Completer();
  bool _isRunning = false;
  int _arrived = 0;
  Timer? _timer;
  Timer? _limit;

  /// Completes when nothing waits at the server any more, or the connection ended.
  /// A server that says nothing for [patience] has nothing.
  Future<void> doneWithin(Duration patience) {
    if (!_done.isCompleted) _expect(patience, _arrived);
    return _done.future;
  }

  void _expect(Duration patience, int arrived) {
    _limit = Timer(patience, () {
      if (arrived == _arrived) return stop();
      _expect(patience, _arrived);
    });
  }

  /// Takes note of [stanza], whatever it is.
  void note(WaNode stanza) {
    if (stanza.tag == 'ib') {
      if (stanza.child('offline_preview') != null) return _begin();
      if (stanza.child('offline') case final end?) return _finish(end);
    }
    if (!_isRunning || stanza['offline'] == null) return;
    _arrived++;
    _timer?.cancel();
    _timer = Timer(pause, _goOn);
  }

  void stop() {
    _isRunning = false;
    _timer?.cancel();
    _limit?.cancel();
    if (!_done.isCompleted) _done.complete();
  }

  void _begin() {
    _isRunning = true;
    _askForMore();
  }

  void _finish(WaNode end) {
    stop();
    _log.info('Fetched what waited: ${end.number('count') ?? 0} stanzas');
  }

  Future<void> _goOn() async {
    final arrived = _arrived;
    await _handled();
    // More of the same batch came meanwhile, and has a timer of its own.
    if (!_isRunning || arrived != _arrived) return;
    _askForMore();
  }

  void _askForMore() => _ask(
    const WaNode(
      'ib',
      children: [
        WaNode('offline_batch', attributes: {'count': '$batch'}),
      ],
    ),
  );
}
