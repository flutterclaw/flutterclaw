import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/client.dart';

final Logger _log = Logger('fc.whatsapp.work');

/// Counts what is being done with stanzas, and keeps the phone awake for it.
///
/// Decrypting a message takes several steps, some of which ask the server. A phone
/// that falls asleep in between would answer minutes later. All work that overlaps
/// shares one lease.
final class StanzaWork {
  StanzaWork(this._clock, this._stayAwake);

  /// How long the phone is kept awake for work that does not come to an end.
  static const longest = Duration(seconds: 10);

  final Clock _clock;
  final WaStayAwake? _stayAwake;
  int _running = 0;
  Completer<void>? _idle;
  Future<void Function()>? _lease;
  Duration _leasedAt = Duration.zero;

  /// Completes when nothing is being done.
  Future<void> get idle =>
      _running == 0 ? Future.value() : (_idle ??= Completer()).future;

  /// Runs [body] and gives its result.
  Future<T> during<T>(Future<T> Function() body) async {
    _running++;
    _stayUp();
    try {
      return await body();
    } finally {
      if (--_running == 0) {
        _letGo();
        _idle?.complete();
        _idle = null;
      }
    }
  }

  /// Runs [body] for a stanza, for which nobody waits. When it fails the stanza was
  /// not acknowledged, and the server brings it again some time.
  void start(String tag, Future<void> Function() body) =>
      unawaited(during(() => _guarded(tag, body)));

  static Future<void> _guarded(String tag, Future<void> Function() body) async {
    try {
      await body();
    } on Object catch (error, stack) {
      // Only what kind of error: its text could have a message in it.
      _log.warning('A $tag failed: ${error.runtimeType}', null, stack);
    }
  }

  void _stayUp() {
    final now = _clock.elapsed();
    if (_lease != null && now - _leasedAt < longest) return;
    _letGo();
    _leasedAt = now;
    _lease = _stayAwake?.call(longest);
  }

  void _letGo() {
    _lease?.then((release) => release()).ignore();
    _lease = null;
  }
}
