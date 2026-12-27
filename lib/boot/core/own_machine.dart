import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_core/fc_core.dart'
    show CancelToken, HttpCall, HttpReply, HttpRequester, MessageSocket;
import 'package:fc_daemon/fc_daemon.dart' show NodeIsolate, RemoteGone;

/// The way to the agents of this phone, which is one of the machines of the
/// app. They live in an isolate that comes and goes, so every connection and
/// every request goes to the one that is there at that moment.
final class OwnMachineLine implements HttpRequester {
  const OwnMachineLine(this._node);

  final Live<NodeIsolate?> _node;

  /// Waits for the agents. While they cannot start there is nothing to try
  /// again and again; the pages show why.
  Future<MessageSocket> dial(CancelToken cancel) async {
    final now =
        _node.value ??
        await cancel.race(
          _node.changes
              .firstWhere((node) => node != null)
              // The app is being closed.
              .onError<StateError>((_, _) => null),
        );
    return (now ?? (throw const RemoteGone())).openSocket();
  }

  @override
  Future<HttpReply> send(HttpCall call) async =>
      (_node.value ?? (throw const RemoteGone())).http.send(call);

  /// Whoever starts the agents ends them.
  @override
  void close() {}
}
