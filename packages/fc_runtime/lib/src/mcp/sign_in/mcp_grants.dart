import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/mcp_server.dart';
import '../../api/refusal.dart';
import '../../api/service_sign_in.dart';
import '../../kernel/kernel.dart';
import '../mcp_protocol.dart';
import '../mcp_settings.dart' show originOfServer;
import 'mcp_grant.dart';
import 'mcp_token_client.dart';

final Logger _log = Logger('fc.mcp');

/// The sign-ins at servers that are done: keeps them in the keychain, and keeps
/// them valid.
///
/// As with the other secrets, a note in the database says what server one
/// belongs to. It also remembers that one has ended, so that nobody is asked
/// again in vain, and the app can say so after a restart.
final class McpGrants {
  McpGrants(this._kernel, this._tokens);

  /// How long before its end a token is renewed.
  static const Duration _margin = Duration(minutes: 2);
  static const String _ended = 'ended:';

  final Kernel _kernel;
  final McpTokenClient _tokens;
  final Map<String, _Renewal> _renewals = {};
  final CancelToken _life = CancelToken();

  static String secretOf(String name) => 'mcp_sign_in_$name';
  static String _noteOf(String name) => 'mcp.sign_in.$name';

  /// How the sign-in at [server] is doing.
  McpSignIn of(McpServer server) {
    final url = server.url;
    final note = _kernel.storage.read(_noteOf(server.name));
    if (url == null || note == null) return McpSignIn.none;
    final origin = originOfServer(url);
    return switch (note) {
      _ when note == origin => McpSignIn.active,
      _ when note == '$_ended$origin' => McpSignIn.ended,
      _ => McpSignIn.none,
    };
  }

  /// The token for a request to [server], or null without a sign-in.
  Future<String?> tokenFor(McpServer server) async {
    final grant = await _read(server);
    if (grant == null) return null;
    final expiresAt = grant.expiresAt;
    if (expiresAt == null || grant.refreshToken == null) return grant.token;
    final now = _kernel.now;
    if (now.isBefore(expiresAt.subtract(_margin))) return grant.token;
    final renewed = _renew(server, grant);
    // It is good for a while, so nobody has to wait for the new one.
    if (now.isBefore(expiresAt)) {
      unawaited(renewed.then<void>((_) {}, onError: (Object _) {}));
      return grant.token;
    }
    return (await renewed)?.token;
  }

  /// The server has not accepted [refused]. Returns whether there is another
  /// token to try.
  Future<bool> replace(McpServer server, String refused) async {
    final grant = await _read(server);
    if (grant == null) return false;
    if (grant.token != refused) return true;
    if (grant.refreshToken == null) {
      // While it should still be good, the server may think better of it.
      final expiresAt = grant.expiresAt;
      if (expiresAt != null && !_kernel.now.isBefore(expiresAt)) _end(server);
      return false;
    }
    return await _renew(server, grant) != null;
  }

  /// What the user has already agreed to at [server].
  Future<String?> scopeOf(McpServer server) async =>
      (await _read(server))?.scope;

  Future<McpGrant?> _read(McpServer server) async {
    if (of(server) != McpSignIn.active) return null;
    final grant = McpGrant.read(
      await _kernel.host.secrets.read(secretOf(server.name)),
    );
    // It may be the one of another server by now. The note changes first.
    if (of(server) != McpSignIn.active) return null;
    if (grant == null || grant.origin != originOfServer(server.url!)) {
      // The keychain did not come along to this phone.
      _end(server);
      return null;
    }
    return grant;
  }

  /// Null when the sign-in has ended. A token that was given in exchange can be
  /// used once at most services, so there is never more than one renewal, and it
  /// goes on when whoever asked for it does not wait any more.
  Future<McpGrant?> _renew(McpServer server, McpGrant grant) {
    final name = server.name;
    // The user may have signed out since the grant was read.
    if (of(server) != McpSignIn.active) return Future.value();
    final known = _renewals[name];
    if (known != null) return known.result;
    final renewal = _Renewal(_life.child());
    _renewals[name] = renewal;
    return renewal.result = _renewed(server, grant, renewal.cancel)
        .whenComplete(() {
          if (identical(_renewals[name], renewal)) _renewals.remove(name);
          renewal.cancel.dispose();
        });
  }

  Future<McpGrant?> _renewed(
    McpServer server,
    McpGrant grant,
    CancelToken cancel,
  ) async {
    try {
      final next = await _tokens.renew(grant, server.url!, cancel);
      if (of(server) != McpSignIn.active) {
        unawaited(_giveBack(next));
        return null;
      }
      // Before its first use, because the old one may be worth nothing now.
      await _write(server.name, next);
      return next;
    } on McpGrantEnded {
      if (!cancel.isCancelled) {
        _log.info('The sign-in at ${server.name} has ended');
        _end(server);
      }
      return null;
    } on CancelledException {
      return null;
    } on RuntimeRefusal catch (error) {
      throw McpTransportError(
        'The sign-in could not be renewed. ${error.detail ?? ''}'.trim(),
        wasExecuted: false,
        quotesServer: SignInProblem.quotesService(error),
      );
    }
  }

  void _end(McpServer server) {
    _kernel.storage.write(
      _noteOf(server.name),
      '$_ended${originOfServer(server.url!)}',
    );
    _kernel.toolsChanged();
  }

  Future<void> _write(String name, McpGrant grant) =>
      _kernel.host.secrets.write(secretOf(name), jsonEncode(grant.toJson()));

  /// Keeps [grant] for the server [name], in place of the one before.
  Future<void> keep(String name, McpGrant grant) async {
    await forget(name);
    await _write(name, grant);
    _kernel.storage.write(_noteOf(name), grant.origin);
  }

  /// Signs out of the server [name], on this phone and at the service.
  Future<void> forget(String name) async {
    final note = _kernel.storage.read(_noteOf(name));
    // Before anything is waited for, so that nobody uses or renews it any more.
    if (note != null && !note.startsWith(_ended)) {
      _kernel.storage.write(_noteOf(name), '$_ended$note');
    }
    final renewal = _renewals.remove(name);
    renewal?.cancel.cancel('signed out');
    await renewal?.result.then<void>((_) {}, onError: (Object _) {});
    if (note == null) return;
    final grant = McpGrant.read(
      await _kernel.host.secrets.read(secretOf(name)),
    );
    _kernel.storage.write(_noteOf(name), null);
    await _kernel.host.secrets.delete(secretOf(name));
    if (grant != null) unawaited(_giveBack(grant));
  }

  Future<void> _giveBack(McpGrant grant) async {
    try {
      await _tokens.revoke(grant, Uri.parse(grant.origin), _life);
    } on Exception catch (error) {
      _log.fine('Giving a token back failed: ${error.runtimeType}');
    }
  }

  void close() => _life.cancel('The app is closing.');
}

final class _Renewal {
  _Renewal(this.cancel);

  final CancelToken cancel;
  late final Future<McpGrant?> result;
}
