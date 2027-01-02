import 'dart:async';

import '../../api/mcp_server.dart';
import '../../api/service_sign_in.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/address_guard.dart';
import '../../tools/net/safe_http.dart';
import '../mcp_protocol.dart' show McpAccessMissing, McpLoginRequired;
import '../mcp_refusal.dart' show shownReason;
import '../mcp_server_check.dart';
import '../mcp_settings.dart';
import '../registered_app.dart';
import 'mcp_authority.dart';
import 'mcp_challenge.dart';
import 'mcp_grant.dart';
import 'mcp_grants.dart';
import 'mcp_sign_ins.dart';
import 'mcp_token_client.dart';

/// How this app proves to servers that it may act for the user: with a key that
/// they typed in, or with a sign-in that they did in a browser.
final class McpLogins {
  McpLogins(
    this._kernel,
    this._settings,
    this._http, {
    required this._appFor,
    required this._pause,
  });

  static const String _bearer = 'Bearer ';

  final Kernel _kernel;
  final McpSettings _settings;
  final SafeHttp _http;

  /// How this app is registered at a service, if somebody had to do that.
  final RegisteredApp? Function(McpServer server) _appFor;
  final Future<void> Function(Duration) _pause;
  late final McpTokenClient _tokens = McpTokenClient(_http, _kernel.clock);
  late final McpGrants grants = McpGrants(_kernel, _tokens);
  late final McpSignIns _signIns = McpSignIns(
    _kernel,
    McpDiscovery(_http),
    _tokens,
    _pause,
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

  /// The servers of which a tool needs more access than the user has given.
  final Set<String> _wantsMore = {};

  /// The server [name] wants another login, for the reason in [error].
  void wants(String name, McpLoginRequired error) {
    if (error.scope case final scope?) _wanted[name] = scope;
    // The page of the server offers it.
    if (error.isForMore && _wantsMore.add(name)) _kernel.toolsChanged();
  }

  /// Whether [server] gets a key or a sign-in with each request.
  bool isThere(McpServer server) =>
      _settings.hasCredential(server) || of(server) == McpSignIn.active;

  /// What to say when the login at [server] is fine but does not cover a call.
  ///
  /// The user is asked for more only as long as that can help: not for what the
  /// service has not given to them before, and not for what it says it gave.
  Future<McpAccessMissing> missing(
    McpServer server,
    McpLoginRequired error,
  ) async {
    final needs = shownReason(error.shownScope ?? '');
    McpAccessMissing telling(String advice) => McpAccessMissing(
      'The service refused this call, because the login there does not cover '
      'it${needs == null ? '' : ' (needs: $needs)'}. Its other tools go on '
      'working. $advice',
      quotesServer: needs != null,
    );
    if (_settings.hasCredential(server)) {
      return telling(
        'Do not call this tool again. Tell the user: a key that covers it can '
        'be entered in the app, under Connectors.',
      );
    }
    final grant = await grants.at(server);
    if (grant != null && grant.hasInVain(error.scope)) {
      return telling(
        'The user has signed in for this and the service still does not allow '
        'it, so their account or plan may not have it. Do not call this tool '
        'again and do not ask them to sign in again. Tell them. Once their '
        'account has it, they sign out and in again in the app, under '
        'Connectors.',
      );
    }
    wants(server.name, error);
    return telling(
      'Do not call this tool again before the user has allowed it. Ask them '
      'whether they want to. In a chat with them, mcp_manage with connect and '
      'its name shows them a button for that. They can also do it in the app, '
      'under Connectors.',
    );
  }

  /// Whether a tool of [server] needs more access than the user has given. Its
  /// other tools go on working, so their answers do not change that.
  bool needsMore(McpServer server) =>
      _wantsMore.contains(server.name) && of(server) == McpSignIn.active;

  /// Signs out of the server [name]. What it wanted means nothing to the next
  /// one with that name.
  Future<void> forget(String name) {
    _wanted.remove(name);
    _wantsMore.remove(name);
    return grants.forget(name);
  }

  Future<ServiceSignIn> start(McpServer server) async {
    final McpServer(:name, :url) = server;
    checkServerName(name);
    final problem = url == null
        ? 'A program has no sign-in of its own.'
        : refusalOfUrl(url, isTrusted: true);
    if (problem != null) throw invalid('url', problem);
    if (!canSignInAt(url!)) {
      throw SignInProblem.notOffered.refusal(
        'The address is not encrypted, so others could take over the sign-in.',
      );
    }
    final before = _settings.find(name);
    final isSame =
        before != null &&
        McpSettings.originOf(before) == McpSettings.originOf(server);
    return _signIns.start(
      server,
      isSame ? await _settings.addresses.of(before) : url,
      app: _appFor(server),
      scope: isSame
          ? joinedScopes((await grants.at(before))?.scope, _wanted[name])
          : null,
    );
  }

  void take(String id, Uri redirect) => _signIns.take(id, redirect);

  Future<SignedIn> finish(String id) async {
    final (:server, :grant) = await _signIns.finish(id);
    final before = await grants.at(server);
    final wanted = _wanted.remove(server.name);
    final isForMore = _wantsMore.remove(server.name);
    return (
      server: server,
      grant: grant.without({
        ...?before?.refused,
        if (isForMore) ...McpGrant.namesIn(wanted),
      }),
    );
  }

  void cancel(String id) => _signIns.cancel(id);

  Future<void> close() async {
    _signIns.close();
    grants.close();
    await _toShow.close();
  }
}
