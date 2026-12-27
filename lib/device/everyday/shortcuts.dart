import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../outside/links.dart';
import '../permissions/guard.dart';
import 'on_screen.dart';

/// Runs shortcuts of Apple's app through its `x-callback-url`. That app comes to
/// the front, and opens a link to this one when it is done.
final class PhoneShortcuts implements Shortcuts {
  PhoneShortcuts(
    this._system, {
    required this._isOnScreen,
    this._open = openWithSystem,
    this._timers = Timer.new,
    Random? random,
  }) : _random = random ?? Random.secure();

  /// The first part of the links that come back. They mean nothing to the rest of
  /// the app.
  static const String host = 'shortcut-result';

  final NativeSystem _system;
  final bool Function() _isOnScreen;
  final OpenAddress _open;
  final Timer Function(Duration, void Function()) _timers;
  final Random _random;
  bool _isRunning = false;

  /// iOS stops the app while the other one is in front. When it goes on, a timer
  /// that ran out meanwhile is faster than the link that brought it back.
  static const Duration _grace = Duration(seconds: 3);

  static const String _what = 'run this shortcut';

  @override
  Future<String?> run(
    String name, {
    String? input,
    Duration timeout = const Duration(minutes: 1),
    CancelToken? cancel,
  }) => guard(_what, () async {
    cancel?.throwIfCancelled();
    requireScreen(_isOnScreen(), 'run a shortcut');
    if (_isRunning) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'Another shortcut is running. Try again when it is done.',
      );
    }
    _isRunning = true;
    try {
      return await _run(name, input, timeout, cancel ?? CancelToken.never);
    } finally {
      _isRunning = false;
    }
  });

  Future<String?> _run(
    String name,
    String? input,
    Duration timeout,
    CancelToken cancel,
  ) async {
    // Any app and any page can open our links. Only the one that was asked knows
    // this.
    final id = [
      for (var i = 0; i < 16; i++)
        _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final answer = Completer<String?>();
    // An error that comes while the app is still being opened has no listener.
    answer.future.ignore();
    final links = _system.events.listen((event) {
      if (event case Launched(launch: NativeLaunch(:final uri?))) {
        _take(Uri.tryParse(uri), id, answer);
      }
    });
    Timer? timer;
    try {
      if (!await _open(_address(name, input, id))) {
        throw const PhoneUnavailable(
          Obstacle.unsupported,
          'The Shortcuts app is not on this phone.',
        );
      }
      timer = _timers(timeout, () {
        timer = _timers(_grace, () {
          if (answer.isCompleted) return;
          answer.completeError(
            const PhoneFailed(
              'The shortcut was started, but gave no answer in time. It may '
              'still be running, or wait for the user in the Shortcuts app.',
            ),
          );
        });
      });
      return await cancel.race(answer.future);
    } finally {
      timer?.cancel();
      unawaited(links.cancel());
    }
  }

  static Uri _address(String name, String? input, String id) {
    String back(String how) =>
        Uri.encodeComponent('flutterclaw://$host/$id/$how');
    // Uri would write spaces as plus signs, which Shortcuts takes literally.
    final query = [
      'name=${Uri.encodeComponent(name)}',
      if (input != null) ...[
        'input=text',
        'text=${Uri.encodeComponent(input)}',
      ],
      'x-success=${back('done')}',
      'x-cancel=${back('cancelled')}',
      'x-error=${back('failed')}',
    ].join('&');
    return Uri.parse('shortcuts://x-callback-url/run-shortcut?$query');
  }

  static void _take(Uri? link, String id, Completer<String?> answer) {
    if (link == null || link.host != host || answer.isCompleted) return;
    if (link.pathSegments case [final its, final how] when its == id) {
      final parameters = _parametersOf(link);
      switch (how) {
        case 'done':
          answer.complete(parameters['result']);
        case 'cancelled':
          answer.completeError(
            const PhoneUnavailable(
              Obstacle.dismissed,
              'The user stopped the shortcut.',
            ),
          );
        case 'failed':
          final why = _short(parameters['errorMessage'] ?? '');
          answer.completeError(
            PhoneFailed(
              why.isEmpty
                  ? 'The shortcut failed.'
                  : 'The shortcut failed. The Shortcuts app says: $why',
            ),
          );
      }
    }
  }

  static String _short(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.characters.take(300).toString();
  }

  /// By hand, because Uri takes a plus sign for a space.
  static Map<String, String> _parametersOf(Uri link) {
    final found = <String, String>{};
    for (final part in link.query.split('&')) {
      final at = part.indexOf('=');
      if (at < 0) continue;
      try {
        found[part.substring(0, at)] = Uri.decodeComponent(
          part.substring(at + 1),
        );
      } on FormatException {
        // Not text. The shortcut has run all the same.
      }
    }
    return found;
  }
}
