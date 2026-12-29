import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../store/whatsapp_db.dart';
import 'wa_server.dart';

final Logger _log = Logger('fc.whatsapp.version');

/// The version of WhatsApp Web that this client is compatible with.
///
/// The server turns old ones away at some time. Then, and only then, the present
/// one is looked up at WhatsApp, so that people do not have to wait for a release
/// of this app.
final class WaVersion {
  WaVersion(this._db, this._server);

  /// Raise it with a release, after reading what changed in the protocol.
  static const newestKnown = 1060042243;

  static const _fact = 'web revision';

  final WhatsAppDb _db;
  final WaServer _server;

  List<int> get current => [2, 3000, _revision];

  int get _revision {
    final found = this.found;
    return found != null && found > newestKnown ? found : newestKnown;
  }

  /// How long to wait before the server is asked again, when only the network
  /// kept us from looking.
  static const _pause = Duration(minutes: 5);

  /// Looks for a newer version. Gives whether there is one, which is then the
  /// [current] one. Throws [WaClosed] when nobody could look: that says nothing
  /// about this client, and the next attempt looks again.
  Future<bool> follow(CancelToken cancel) async {
    final int? newest;
    try {
      newest = await _server.newestRevision(cancel);
    } on Exception catch (error) {
      cancel.throwIfCancelled();
      _log.warning('No newer version was found: ${error.runtimeType}');
      throw const WaClosed(WaEnd.lost, retryAfter: _pause);
    }
    cancel.throwIfCancelled();
    if (newest == null || newest <= _revision) return false;
    _log.info('The server wants a newer version, and there is one');
    found = newest;
    return true;
  }

  /// What [follow] found, to be kept when everything else is forgotten.
  int? get found => _db.facts.readNumber(_fact);
  set found(int? revision) => _db.facts.writeNumber(_fact, revision);
}
