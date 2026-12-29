import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../app/services/server_watch.dart';
import '../../local/this_phone.dart' show ChannelView;
import 'link_gaps.dart';

/// Listens to what happens anyway. Nothing here wakes the phone.
final class PhoneServerWatch implements ServerWatch {
  PhoneServerWatch({
    required this.isServed,
    required Live<List<ChannelView>> channels,
    required Stream<void> pulses,
    required this._now,
  }) {
    _gaps.take(channels.value, _now());
    _listening = [
      pulses.listen((_) => _lastPulseAt = _now()),
      channels.changes.listen((channels) => _gaps.take(channels, _now())),
    ];
  }

  @override
  final Live<bool> isServed;

  final DateTime Function() _now;
  final LinkGaps _gaps = LinkGaps();
  late final List<StreamSubscription<Object?>> _listening;

  DateTime? _lastPulseAt;

  @override
  DateTime? get lastPulseAt => _lastPulseAt;

  @override
  List<LinkGap> gapsOf(String channelId) => _gaps.of(channelId, _now());

  /// A phone answers itself in milliseconds. Whoever waits longer has met a wall.
  static const Duration _patience = Duration(seconds: 5);

  @override
  Future<bool> answersAt(Uri address) async {
    final client = HttpClient()
      ..connectionTimeout = _patience
      // The proxy of the network does not know this phone.
      ..findProxy = (_) => 'DIRECT';
    try {
      return await _ask(
        client,
        address.replace(path: '/api/health'),
      ).timeout(_patience);
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Something else could have taken the port.
  static Future<bool> _ask(HttpClient client, Uri address) async {
    final request = await client.getUrl(address);
    request.followRedirects = false;
    final answer = await request.close();
    if (answer.statusCode != HttpStatus.ok) return false;
    final text = await utf8.decodeStream(answer.take(8));
    return switch (jsonDecode(text)) {
      {'ok': true, 'auth_required': true} => true,
      _ => false,
    };
  }

  Future<void> close() =>
      [for (final subscription in _listening) subscription.cancel()].wait;
}
