import 'dart:async';

import '../../api/mcp_server.dart';
import '../../api/service_sign_in.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/address_guard.dart';
import '../../tools/net/safe_http.dart';
import '../mcp_server_check.dart';
import '../mcp_settings.dart';
import 'mcp_authority.dart';
import 'mcp_challenge.dart';
import 'mcp_grants.dart';
import 'mcp_sign_ins.dart';
import 'mcp_token_client.dart';

/// How this app proves to servers that it may act for the user: with a key that
/// they typed in, or with a sign-in that they did in a browser.
final class McpLogins {
  McpLogins(this._kernel, this._settings, this._http);

  static const String _bearer = 'Bearer ';

  final Kernel _kernel;
  final McpSettings _settings;
  final SafeHttp _http;
  late final McpTokenClient _tokens = McpTokenClient(_http, _kernel.clock);
  late final McpGrants grants = McpGrants(_kernel, _tokens);
  late final McpSignIns _signIns = McpSignIns(
    _kernel,
    McpDiscovery(_http),
    _tokens,
  );
  final StreamController<ServiceSignIn> _toShow = StreamController.broadcast();

  /// The access that servers said a login must cover.
  final Map<String, String> _wanted = {};

  Stream<ServiceSignIn> get toShow => _toShow.stream;

  /// Returns whether anybody is there to show it.
  bool show(ServiceSignIn signIn) {
    if (!_toShow.hasListener) return false;
    _toShow.add(signIn);
    return true;
  }

  /// How the sign-in at [server] is doing. A key comes first.
  McpSignIn of(McpServer server) =>
      _settings.hasCredential(server) ? McpSignIn.none : grants.of(server);

  /// The headers with secrets for a request to [server].
  Future<Map<String, String>> headersFor(McpServer server) async {
    final headers = await _settings.credentialsFor(server);
    if (_settings.hasCredential(server)) return headers;
    final token = await grants.tokenFor(server);
    return token == null
        ? headers
        : {...headers, 'authorization': '$_bearer$token'};
  }

  /// The server did not accept [refused]. Returns whether there is something
  /// else to try.
  Future<bool> renew(McpServer server, Map<String, String> refused) async {
    final sent = refused['authorization'] ?? '';
    return sent.startsWith(_bearer) &&
        !_settings.hasCredential(server) &&
        await grants.replace(server, sent.substring(_bearer.length));
  }

  /// The server [name] wants a login that covers [scope].
  void wants(String name, String? scope) {
    if (scope != null) _wanted[name] = scope;
  }

  Future<ServiceSignIn> start(McpServer server) async {
    final McpServer(:name, :url) = server;
    checkServerName(name);
    final problem = url == null
        ? 'A program has no sign-in of its own.'
        : refusalOfUrl(url, isTrusted: true);
    if (problem != null) throw invalid('url', problem);
    final before = _settings.find(name);
    final isSame =
        before != null &&
        McpSettings.originOf(before) == McpSettings.originOf(server);
    return _signIns.start(
      server,
      isSame ? await _settings.addresses.of(before) : url!,
      scope: isSame
          ? joinedScopes(await grants.scopeOf(before), _wanted[name])
          : null,
    );
  }

  void take(String id, Uri redirect) => _signIns.take(id, redirect);

  Future<SignedIn> finish(String id) async {
    final done = await _signIns.finish(id);
    _wanted.remove(done.server.name);
    return done;
  }

  void cancel(String id) => _signIns.cancel(id);

  Future<void> close() async {
    _signIns.close();
    grants.close();
    await _toShow.close();
  }
}
