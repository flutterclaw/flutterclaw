import 'dart:async';

import 'package:fc_core/fc_core.dart';

/// Whether a page is loading, put together from what the systems report. They
/// skip events, and send those of a page that was left behind.
final class PageLoad {
  PageLoad({this._grace = const Duration(milliseconds: 100)});

  /// A finished page often goes on to another one at once.
  final Duration _grace;
  final StreamController<void> _turns = StreamController.broadcast();

  bool _isLoading = false;
  bool _hasStarted = false;
  int _arrivals = 0;
  Uri? _goal;
  String? _failure;

  bool get isLoading => _isLoading;

  /// Whether anything of the page that was asked for has arrived.
  bool get hasStarted => _hasStarted;

  /// How many documents have arrived since the beginning.
  int get arrivals => _arrivals;

  /// Why it could not be loaded.
  String? get failure => _failure;

  /// [goal] is where it goes when the app sends it there.
  void expect([Uri? goal]) {
    _isLoading = true;
    _hasStarted = false;
    _goal = goal;
    _failure = null;
    _turn();
  }

  void started() {
    // An error page starts after the failure it is about.
    _isLoading = _failure == null;
    if (_failure == null) _arrivals++;
    _hasStarted = true;
    _turn();
  }

  void moved(Uri? address) {
    // Another place in the same document. Nothing is loaded for it.
    if (!_isLoading || _hasStarted || address == null) return;
    if (_goal != null && _goal != address) return;
    _arrivals++;
    _end(hasStarted: true);
  }

  void finished() {
    // Otherwise the end of a page that was given up for the new one.
    if (_hasStarted) _end(hasStarted: true);
  }

  void failed(String reason) {
    _failure = reason;
    _end();
  }

  /// It was refused or became a download, and the old page stays.
  void dropped() => _end();

  void _end({bool? hasStarted}) {
    _isLoading = false;
    _hasStarted = hasStarted ?? _hasStarted;
    _turn();
  }

  void _turn() {
    if (!_turns.isClosed) _turns.add(null);
  }

  /// Returns false when it was still loading after [timeout].
  Future<bool> wait(Duration timeout, {CancelToken? cancel}) async {
    final end = Completer<bool>();
    final timer = Timer(timeout, () {
      if (!end.isCompleted) end.complete(false);
    });
    Timer? grace;
    void look() {
      grace?.cancel();
      if (_isLoading || end.isCompleted) return;
      grace = Timer(_grace, () {
        if (!end.isCompleted) end.complete(true);
      });
    }

    final turns = _turns.stream.listen(
      (_) => look(),
      onDone: () {
        if (!end.isCompleted) end.complete(true);
      },
    );
    try {
      look();
      if (_turns.isClosed) return true;
      return await (cancel == null ? end.future : cancel.race(end.future));
    } finally {
      timer.cancel();
      grace?.cancel();
      await turns.cancel();
    }
  }

  void close() {
    _isLoading = false;
    unawaited(_turns.close());
  }
}
