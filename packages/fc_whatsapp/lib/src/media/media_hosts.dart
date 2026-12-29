import 'package:fc_core/fc_core.dart';

import '../connection/wa_connection.dart';
import '../wire/address.dart';
import '../wire/node.dart';

/// Where files go, and what proves that this device may bring some.
typedef MediaPlaces = ({List<String> hosts, String auth});

/// Asks the server for the places of files, and remembers them as long as they
/// hold.
final class MediaHosts {
  MediaHosts(this._connection, this._clock);

  static const _most = 8;
  static const _usualLife = Duration(minutes: 5);

  final WaConnection _connection;
  final Clock _clock;
  MediaPlaces? _places;
  Duration _until = Duration.zero;

  /// Throws what a query throws.
  Future<MediaPlaces> get(CancelToken cancel) async {
    if (_places case final places? when _clock.elapsed() < _until) {
      return places;
    }
    final answer = await _connection.ask(
      const WaNode(
        'iq',
        attributes: {'to': waServer, 'type': 'set', 'xmlns': 'w:m'},
        children: [WaNode('media_conn')],
      ),
      cancel: cancel,
    );
    final node = answer.child('media_conn');
    final seconds = node?.number('ttl');
    _until =
        _clock.elapsed() +
        (seconds == null || seconds < 0
            ? _usualLife
            : Duration(seconds: seconds));
    return _places = (
      hosts: [
        for (final host
            in (node?.childrenNamed('host') ?? const <WaNode>[]).take(_most))
          ?host['hostname'],
      ],
      auth: node?['auth'] ?? '',
    );
  }

  /// A server did not accept what [get] gave.
  void forget() => _places = null;
}
