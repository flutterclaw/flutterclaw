import 'dart:async';

import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../error_kind.dart';
import 'engine_calls.dart';
import 'page_scripts.dart';
import 'web_engine.dart';

final Logger _log = Logger('app.device.web');

/// Runs scripts on a page and says in our words what went wrong.
final class PageCalls {
  PageCalls({required this._page, required this._ended, required this._onHang});

  /// Throws when it is closed.
  final EnginePage Function() _page;
  final Future<void> _ended;

  /// The page answers nothing any more. It would go on using the processor for
  /// as long as it is open.
  final Future<void> Function() _onHang;

  static const PhoneFailed gone = PhoneFailed(
    'The page was closed. Open it again.',
  );

  /// Throws a [TimeoutException] when it takes longer than [timeout].
  Future<Object?> run(
    String body,
    Map<String, Object?> arguments,
    Duration timeout,
  ) async {
    try {
      return await _run(body, arguments, timeout);
    } on ScriptFailed catch (error) {
      // The text can be one of the page, so it stays out of the message.
      _log.fine('A script failed on a page', kindOf(error));
      throw const PhoneFailed(
        'The page changed while it was being used. Look at it again.',
      );
    }
  }

  /// A page that does not answer in time is closed.
  Future<Object?> runOrClose(
    String body,
    Map<String, Object?> arguments,
    Duration timeout,
  ) async {
    try {
      return await run(body, arguments, timeout);
    } on TimeoutException {
      _log.info('A page hangs and is closed');
      await _onHang();
      throw const PhoneFailed(
        'The page did not answer in time and was closed.',
      );
    }
  }

  /// A script of the page that takes too long can wait for something. The page
  /// is only closed when it hangs.
  Future<Object?> runInPage(String body, Duration timeout) async {
    try {
      return await _run(body, const {}, timeout, isOfPage: true);
    } on ScriptFailed catch (error) {
      _log.fine('A script did not run on a page', kindOf(error));
      throw const PhoneFailed(
        'The script did not run. It has a mistake in its syntax, or the page '
        'became another one meanwhile.',
      );
    } on TimeoutException {
      await runOrClose('return 1;', const {}, const Duration(seconds: 5));
      throw PhoneFailed(
        'The script did not end within ${timeout.inSeconds} seconds. What it '
        'has started can go on.',
      );
    }
  }

  Future<void> tap(double x, double y) async {
    final hit = await run(tapScript, {
      'x': x,
      'y': y,
    }, const Duration(seconds: 5));
    switch (hit) {
      case 'nothing':
        throw const PhoneFailed('There is nothing at that place.');
      case 'foreign':
        throw const PhoneFailed(
          'That part comes from another site and cannot be tapped here. Open '
          'it in a tab of its own, or ask the user with browser_ask_user.',
        );
    }
  }

  Future<Object?> _run(
    String body,
    Map<String, Object?> arguments,
    Duration timeout, {
    bool isOfPage = false,
  }) async {
    final page = _page();
    var isWanted = true;
    try {
      return await Future.any([
        page
            .run(body, arguments, isOfPage: isOfPage, isWanted: () => isWanted)
            .timeout(timeout),
        _ended.then((_) => throw gone),
      ]);
    } on ScriptFailed {
      rethrow;
    } on PhoneFailed {
      rethrow;
    } on TimeoutException {
      rethrow;
    } on Exception catch (error) {
      throw engineFailure(error);
    } finally {
      isWanted = false;
    }
  }
}
