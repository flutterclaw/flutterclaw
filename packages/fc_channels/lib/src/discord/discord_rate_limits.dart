import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../adapter/service_client.dart';

/// What a request counts against: the route, and the channel or webhook that
/// gets a budget of its own.
final class DiscordRoute {
  const DiscordRoute(this.template, this.major);

  factory DiscordRoute.of(String method, List<String> segments) {
    var major = '';
    final parts = [method];
    for (var i = 0; i < segments.length; i++) {
      final previous = i == 0 ? '' : segments[i - 1];
      if (previous == 'channels' || previous == 'webhooks') {
        major = segments[i];
        parts.add(':major');
      } else if (previous == 'messages' || previous == 'interactions') {
        parts.add(':id');
      } else if (i > 1 &&
          (segments[i - 2] == 'webhooks' ||
              segments[i - 2] == 'interactions')) {
        parts.add(':token');
      } else {
        parts.add(segments[i]);
      }
    }
    return DiscordRoute(parts.join(' '), major);
  }

  final String template;
  final String major;
}

/// Follows the `X-RateLimit-*` headers, per bucket and globally.
final class DiscordRateLimits {
  DiscordRateLimits(this._clock);

  final Clock _clock;

  /// Route to the bucket name Discord gave it.
  final Map<String, String> _buckets = {};

  /// Bucket and major parameter to the moment it is free again.
  final Map<String, Duration> _blocked = {};
  Duration _globalUntil = Duration.zero;

  Duration waitFor(DiscordRoute route) {
    final until = _blocked[_key(route)] ?? Duration.zero;
    final wait =
        (until > _globalUntil ? until : _globalUntil) - _clock.elapsed();
    return wait > Duration.zero ? wait : Duration.zero;
  }

  /// Learns from an answer and returns how long it asks to wait.
  Duration note(DiscordRoute route, ServiceReply reply) {
    final bucket = reply.headers['x-ratelimit-bucket'];
    if (bucket != null) _buckets[route.template] = bucket;
    final resetAfter = _seconds(reply.headers['x-ratelimit-reset-after']);
    if (reply.status == 429) {
      final body = reply.json;
      final asked =
          _seconds(body['retry_after']) ??
          _seconds(reply.headers['retry-after']) ??
          resetAfter ??
          const Duration(seconds: 1);
      final until = _clock.elapsed() + asked;
      if (body.flag('global') ||
          reply.headers['x-ratelimit-global'] == 'true') {
        _globalUntil = until;
      } else {
        _blocked[_key(route)] = until;
      }
      return asked;
    }
    if (reply.headers['x-ratelimit-remaining'] == '0' && resetAfter != null) {
      _blocked[_key(route)] = _clock.elapsed() + resetAfter;
    }
    return Duration.zero;
  }

  String _key(DiscordRoute route) =>
      '${_buckets[route.template] ?? route.template} ${route.major}';

  static Duration? _seconds(Object? value) {
    final seconds = switch (value) {
      final num number => number.toDouble(),
      final String text => double.tryParse(text),
      _ => null,
    };
    if (seconds == null || !seconds.isFinite) return null;
    return Duration(milliseconds: (max(0, seconds) * 1000).ceil());
  }
}
