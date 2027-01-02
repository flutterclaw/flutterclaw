import 'dart:io';

import 'package:fc_core/fc_core.dart';

import 'limit_scope.dart';
import 'provider_error.dart';

/// When the provider says a refused request can be repeated, or null.
///
/// Structured fields win over the header, which wins over prose: aggregators
/// send a generic header next to the exact reset time.
Duration? retryAfterOf(ProviderError error, DateTime now) {
  if (googleQuotas(error).any((id) => id.contains('PerDay'))) {
    return _untilGoogleCountsAnew(now);
  }
  final payloads = [error.error, error.body, error.metadata];
  for (final payload in payloads) {
    final seconds = payload.number('resets_in_seconds');
    if (seconds != null) return _positive(_seconds(seconds));
    for (final key in const ['resets_at', 'reset_at']) {
      final at = _moment(payload[key]);
      if (at != null) return _positive(at.difference(now));
    }
  }
  final fromHeader = _header(error.headers, now);
  if (fromHeader != null) return fromHeader;
  for (final payload in payloads) {
    final seconds = payload.number('retry_after');
    if (seconds != null) return _positive(_seconds(seconds));
  }
  final relayed = error.metadata.object('headers');
  final wait = relayed?.number('Retry-After');
  if (wait != null) return _positive(_seconds(wait));
  final reset = relayed?.number('X-RateLimit-Reset');
  if (reset != null) {
    final at = _moment(reset);
    if (at != null) return _positive(at.difference(now));
  }
  // google.rpc.RetryInfo and ErrorInfo.
  for (final detail in error.error.objects('details')) {
    final delay =
        detail.text('retryDelay') ??
        detail.object('metadata')?.text('quotaResetDelay');
    final parsed = delay == null ? null : parseDurationText(delay);
    if (parsed != null) return _positive(parsed);
  }
  final end = _endInText(error.message);
  if (end != null) return _positive(end.difference(now));
  return retryAfterInText(error.message);
}

/// Anthropic, for a limit of the month that somebody has set: "You will regain
/// access on 2026-02-01 at 00:00 UTC."
final RegExp _regained = RegExp(
  r'regain access on (\d{4}-\d\d-\d\d) at (\d\d:\d\d) utc\b',
  caseSensitive: false,
);

/// Z.AI, for a plan: "Usage limit reached for 5 hour. Your limit will reset at
/// 2026-09-04 19:01:25". It means the time in China and does not say so. A time
/// without a zone from anybody else could be off by hours.
final RegExp _planOfZai = RegExp(
  r'limit (?:reached for [^.]{1,40}|exhausted)\.\s*your limit will reset at '
  r'(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d)(?![\d.])(?!\s*(?:z|utc|gmt|[+-]\d))',
  caseSensitive: false,
);

DateTime? _endInText(String text) {
  final regained = _regained.firstMatch(text);
  if (regained != null) {
    return DateTime.tryParse('${regained[1]}T${regained[2]}:00Z');
  }
  final plan = _planOfZai.firstMatch(text);
  return plan == null ? null : DateTime.tryParse('${plan[1]}T${plan[2]}+08:00');
}

/// The requests of a day are counted anew from midnight in California. That is
/// 08:00 UTC, and in summer an hour earlier, when this is an hour late.
Duration _untilGoogleCountsAnew(DateTime now) {
  final utc = now.toUtc();
  final today = DateTime.utc(utc.year, utc.month, utc.day, 8);
  final next = utc.isBefore(today) ? today : today.add(const Duration(days: 1));
  return next.difference(utc);
}

Duration? _header(Map<String, String> headers, DateTime now) {
  final millis = double.tryParse(headers['retry-after-ms'] ?? '');
  if (millis != null) return _positive(_seconds(millis / 1000));
  final value = headers['retry-after']?.trim();
  if (value == null || value.isEmpty) return null;
  final seconds = double.tryParse(value);
  if (seconds != null) return _positive(_seconds(seconds));
  try {
    return _positive(HttpDate.parse(value).difference(now));
  } on HttpException {
    return parseDurationText(value);
  }
}

Duration _seconds(double value) =>
    Duration(milliseconds: (value.clamp(0, 1e9) * 1000).round());

Duration? _positive(Duration duration) =>
    duration > Duration.zero ? duration : null;

/// Epoch seconds, epoch milliseconds or an ISO 8601 date.
DateTime? _moment(Object? value) => switch (value) {
  final num n when n > 1e11 => DateTime.fromMillisecondsSinceEpoch(
    n.round(),
    isUtc: true,
  ),
  final num n when n > 1e9 => dateTimeFromEpochSeconds(n),
  final String text => _moment(num.tryParse(text)) ?? DateTime.tryParse(text),
  _ => null,
};

const String _amount =
    r'(\d+(?:\.\d+)?)\s*'
    r'(milliseconds?|ms|seconds?|secs?|s|minutes?|mins?|m|hours?|hrs?|hr|h|'
    r'days?|d)(?![a-z])';
final RegExp _amounts = RegExp(_amount, caseSensitive: false);
final RegExp _explicit = RegExp(
  r'(?:try again|retry|retrying)(?:\s+\w+)?\s*(?:in|after)?\s*:?\s*'
  '((?:$_amount[\\s,]*(?:and\\s+)?)+)',
  caseSensitive: false,
);
final RegExp _reset = RegExp(
  r'resets?\s*(?:in|after)\s*:?\s*'
  '((?:$_amount[\\s,]*(?:and\\s+)?)+)',
  caseSensitive: false,
);

/// Finds phrases such as "try again in 6m0s" or "resets in 4hr 5min".
Duration? retryAfterInText(String text) {
  final match = _explicit.firstMatch(text) ?? _reset.firstMatch(text);
  return match == null ? null : parseDurationText(match[1]!);
}

/// Adds up amounts such as `6m0s`, `33.4s` or `6 days 4 hours`.
Duration? parseDurationText(String text) {
  var total = 0.0;
  var found = false;
  for (final match in _amounts.allMatches(text)) {
    final unit = match[2]!.toLowerCase();
    final seconds = switch (unit) {
      'ms' || 'millisecond' || 'milliseconds' => 0.001,
      _ when unit.startsWith('s') => 1,
      _ when unit.startsWith('m') => 60,
      _ when unit.startsWith('h') => 3600,
      _ => 86400,
    };
    total += double.parse(match[1]!) * seconds;
    found = true;
  }
  return found ? _positive(_seconds(total)) : null;
}
