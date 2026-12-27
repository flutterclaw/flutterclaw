import 'dart:async';

import 'auth/client_record.dart';

/// A client that is connected right now, whatever its protocol.
abstract interface class LiveConnection {
  /// Unique among the connections of this process.
  String get id;

  /// Null while the client has not signed in yet.
  Caller? get caller;

  /// `hermes`, `openclaw` or `api`.
  String get protocol;

  /// Name and version the client reports, once it did.
  String? get app;

  /// Empty for the app itself.
  String get address;

  /// Whether it comes from this phone.
  bool get isLocal;
  DateTime get connectedAt;

  /// Ends the connection because its client lost its access. The client must
  /// be told so in the way its protocol foresees, or it reconnects for ever.
  void signOut();

  /// Ends the connection for another reason. The client may come back.
  void drop();
}

/// Every open connection of the gateway.
final class LiveConnections {
  final Map<String, LiveConnection> _all = {};
  final StreamController<void> _changes = StreamController.broadcast();

  List<LiveConnection> get all => List.unmodifiable(_all.values);

  /// Emits when somebody connects, signs in or leaves.
  Stream<void> get changes => _changes.stream;

  void add(LiveConnection connection) {
    _all[connection.id] = connection;
    _changes.add(null);
  }

  void remove(LiveConnection connection) {
    if (_all.remove(connection.id) != null) _changes.add(null);
  }

  /// Reports that something about a connection changed, such as its name.
  void updated() => _changes.add(null);

  bool isConnected(String clientId) =>
      _all.values.any((c) => c.caller?.id == clientId);

  /// Whether a connected client may answer approval requests.
  bool get someoneCanApprove =>
      _all.values.any((c) => c.caller?.principal.canApprove ?? false);

  void signOut(String clientId) {
    for (final connection in [..._all.values]) {
      if (connection.caller?.id == clientId) connection.signOut();
    }
  }

  /// Drops the connections from other machines, because the owner no longer
  /// lets them reach the phone.
  void dropRemote() {
    for (final connection in [..._all.values]) {
      if (!connection.isLocal) connection.drop();
    }
  }

  void close() => unawaited(_changes.close());
}
