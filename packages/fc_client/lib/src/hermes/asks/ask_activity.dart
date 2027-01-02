import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../line.dart';

/// Tells a server that the user is filling in the card of a question. Nobody
/// waits for that, and a server that refuses it goes on as it always did.
final class AskActivity {
  AskActivity(this._line, this._clock);

  static final Logger _log = Logger('fc.client.hermes.activity');

  /// Servers wait for minutes, and every key that is pressed comes here.
  static const Duration interval = Duration(seconds: 15);

  final HermesLine _line;
  final Clock _clock;
  String? _last;
  Duration _at = Duration.zero;

  void report(ClarifyPrompt prompt) {
    final now = _clock.elapsed();
    if (_last == prompt.promptId && now - _at < interval) return;
    _last = prompt.promptId;
    _at = now;
    unawaited(
      _line.gateway.prompts.reportActivity(prompt).onError<Object>((error, _) {
        _log.fine('Not told that somebody answers: ${error.runtimeType}');
      }),
    );
  }
}
