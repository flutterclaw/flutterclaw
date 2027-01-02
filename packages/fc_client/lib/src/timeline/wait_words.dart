/// What a turn waits for, as machines say it.
library;

import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';

/// What [event] says that the turn waits for. Null when it says nothing of that.
WorkPause? waitOf(StatusUpdateEvent event, {required DateTime now}) {
  final told = switch (event.waitsFor) {
    'provider' => WorkPauseReason.provider,
    'limit' => WorkPauseReason.limit,
    'network' => WorkPauseReason.network,
    'phone' => WorkPauseReason.phone,
    _ => null,
  };
  if (told != null) return WorkPause(told, until: event.retryAt);
  // A Hermes server only has words for people.
  final seconds = double.tryParse(_retry.firstMatch(event.text)?[1] ?? '');
  if (seconds == null || seconds > 86400) return null;
  return WorkPause(
    _reasonIn(event.text),
    until: now.add(Duration(milliseconds: (seconds * 1000).round())),
  );
}

/// What the [line] says that a Hermes server shows while the model works. Most
/// only say that it does, each time in another way. The few that say what it
/// waits for begin with a sign.
WorkPause? waitInLine(String line) {
  final text = line.trim();
  if (_offline.hasMatch(text)) return const WorkPause(WorkPauseReason.network);
  return _waits.hasMatch(text) ? WorkPause(_reasonIn(text)) : null;
}

WorkPauseReason _reasonIn(String text) =>
    _limit.hasMatch(text) ? WorkPauseReason.limit : WorkPauseReason.provider;

final RegExp _retry = RegExp(
  r'retry(?:ing)?\b.*?\bin (\d+(?:\.\d+)?) ?s',
  caseSensitive: false,
);

final RegExp _limit = RegExp(
  r'rate.?limit|\b429\b|quota',
  caseSensitive: false,
);

final RegExp _offline = RegExp(
  r'^🌐\s*waiting for network',
  caseSensitive: false,
  unicode: true,
);

final RegExp _waits = RegExp(
  r'^(?:⏳|⚠\uFE0F?|↻)\s*(?:(?:still\s+)?waiting on|no (?:output|response)|'
  r'rate limited|provider (?:overloaded|temporarily unavailable))',
  caseSensitive: false,
  unicode: true,
);
