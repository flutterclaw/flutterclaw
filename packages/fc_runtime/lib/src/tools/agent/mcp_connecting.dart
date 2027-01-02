import 'package:fc_core/fc_core.dart';

import '../../api/mcp_server.dart';
import '../../api/refusal.dart';
import '../../api/service_sign_in.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../mcp/connectors.dart';
import '../../mcp/sign_in/mcp_authority.dart' show canSignInAt;
import '../net/host_kind.dart';
import '../net/shown_address.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'in_the_app.dart';

/// The part of `mcp_manage` that finds well-known services and lets the user
/// sign in to them.
final class McpConnecting {
  const McpConnecting(this._kernel);

  final Kernel _kernel;

  /// What `connect` is about: a server that is there, one of the connectors, or
  /// the one at [url]. Null when that is nothing.
  McpServer? serverFor(String given, String name, Uri? url) {
    final servers = _kernel.mcp.servers;
    final known = servers
        .where((server) => server.name == given || server.name == name)
        .firstOrNull;
    if (url != null) {
      if (known != null) return known.url == url ? known : null;
      // Without a name it is the one that is there, and not another account.
      final same = given.isEmpty
          ? servers.where((server) => server.url == url).firstOrNull
          : null;
      return same ?? _newAt(url, name);
    }
    if (known != null) return known;
    final connector = connectorFor(given);
    return connector == null
        ? null
        : servers.where(connector.isBehind).firstOrNull ?? connector.server;
  }

  /// A new server at [url]. Next to others there it has a title of its own,
  /// because the descriptions of its tools begin with that.
  McpServer _newAt(Uri url, String name) {
    final server = McpServer(name: name, url: url);
    final connector = Connector.of(server);
    final other = _otherAccount(server);
    final title = connector?.title ?? other?.title ?? other?.name;
    return title == null
        ? server
        : server.copyWith(
            // Short enough that its end is kept, where they differ.
            title: () => other == null
                ? title
                : '${oneLine(title, 57 - name.length)} ($name)',
          );
  }

  /// A server at the address of [server], if that one is not there yet.
  McpServer? _otherAccount(McpServer server) {
    final servers = _kernel.mcp.servers;
    if (servers.any((known) => known.name == server.name)) return null;
    final connector = Connector.of(server);
    return servers
        .where(
          (known) =>
              known.url == server.url || (connector?.isBehind(known) ?? false),
        )
        .firstOrNull;
  }

  static Connector? connectorFor(String given) {
    final wanted = _plain(given);
    return connectors
        .where(
          (connector) =>
              connector.id == wanted || _plain(connector.title) == wanted,
        )
        .firstOrNull;
  }

  static String _plain(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[\s._-]+'), '');

  /// Whether the user has to come to a page for [server].
  static bool opensPage(McpServer server) =>
      obstacleOf(server) == null && !_needsNoLogin(server);

  static bool _needsNoLogin(McpServer server) =>
      Connector.of(server)?.login == ConnectorLogin.none;

  /// Why there is nothing to agree to.
  static String? obstacleOf(McpServer server) {
    if (server.program != null) {
      return 'This one is a program. What it needs is entered in the app, '
          'under Connectors.';
    }
    if (server.state == McpConnectionState.ready && !server.wantsMore) {
      return '${server.title ?? server.name} is connected already, and its '
          'tools are there.${_anotherAccount(server)}';
    }
    if (server.url case final url?
        when !_needsNoLogin(server) && !canSignInAt(url)) {
      return 'The address is not encrypted, so others could take over a '
          'sign-in there. Use one that begins with https.';
    }
    final connector = Connector.of(server);
    return connector?.login != ConnectorLogin.key
        ? null
        : '${connector!.title} takes a key instead of a sign-in. Tell the user '
              'to open Connectors in the app and choose ${connector.title}: it '
              'shows them where to make the key, and they enter it there.';
  }

  /// How the user gets a second account of [server].
  static String _anotherAccount(McpServer server) =>
      switch (Connector.of(server)?.login) {
        ConnectorLogin.none => '',
        ConnectorLogin.key =>
          ' For another account, the user opens it in the app, under '
              'Connectors, and adds the account there.',
        // Who has the key in the address has the account.
        _ when hasStars(server.url!) => '',
        _ =>
          ' For another account of the user, connect with the url '
              '${redactSecrets('${server.url}')} and a new name, such as '
              '${server.name}-work.',
      };

  ToolActionSummary card(McpServer server, Phrases say) {
    final url = server.url;
    return ToolActionSummary(
      action: [
        say('Connect: {name}', {'name': server.title ?? server.name}),
        if (url != null)
          say('Address: {address}', {'address': '${shownAddress(url)}'}),
        if (url != null && url.isScheme('http') && !isAtHome(url))
          say(
            'The connection is not encrypted, so others could read what the '
            'agents send.',
          ),
      ].join('\n'),
      explanation: _needsNoLogin(server)
          ? say(
              'All your agents can then use its tools. What they send to one '
              'goes to this address.',
            )
          : [
              say(
                'You sign in on the page of the service, and the agents never '
                'see your password. All of them can use the service then.',
              ),
              if (_otherAccount(server) != null)
                say(
                  'Your browser may still be signed in with the first account. '
                  'Change to the other one there.',
                ),
            ].join(' '),
      facts: ActionFacts(
        operation: 'connect',
        site: url?.host,
        canBeUndone: true,
      ),
      obstacle: obstacleOf(server),
    );
  }

  ToolResult search(String words, ToolContext context) {
    final wanted = [
      for (final word in wordsIn(words))
        if (word.length > 2) word,
    ];
    final ours = InTheApp.answersTo(words, context, _kernel);
    int points(Connector connector) {
      final name = '${connector.id} ${connector.title}'.toLowerCase();
      // From the beginning of a word, so that "art" does not find a cart.
      final about = ' ${connector.about} ${connector.kind.name}'.toLowerCase();
      var points = 0;
      for (final word in wanted) {
        if (name.contains(word)) points += 3;
        // What reaches everything is no reason to go past the app.
        if (about.contains(' $word') &&
            (ours.isEmpty || connector.kind != ConnectorKind.everything)) {
          points++;
        }
      }
      return points;
    }

    final found = [
      for (final connector in connectors)
        if (points(connector) case final count when wanted.isEmpty || count > 0)
          (connector, count),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final servers = _kernel.mcp.servers;
    return ToolResult(
      text: [
        ...ours,
        if (found.isEmpty && ours.isEmpty)
          'None of the ready ones fits. If the service has an MCP server of '
              'its own, connect takes its address as url; its documentation '
              'names it. Zapier (zapier) reaches thousands of other apps.'
        else if (found.isNotEmpty)
          canonicalJson({
            'connectors': [
              for (final (connector, _) in found.take(_most))
                {
                  'name': connector.id,
                  'title': connector.title,
                  'about': connector.about,
                  'login': connector.login.name,
                  if (servers.where(connector.isBehind).firstOrNull
                      case final server?)
                    'state': server.isEnabled ? server.state.name : 'off',
                },
            ],
          }),
      ].join('\n'),
      summary: context.say('Services found: {count}', {'count': found.length}),
    );
  }

  static const int _most = 60;

  Future<ToolResult> connect(McpServer server, ToolContext context) async {
    final title = oneLine(server.title ?? server.name, 60);
    final McpServer saved;
    if (_needsNoLogin(server)) {
      saved = await _kernel.mcp.save(server.copyWith(isEnabled: true));
    } else {
      saved = await _signedIn(server, title, context.cancel);
    }
    return ToolResult(
      text: saved.state == McpConnectionState.ready
          ? canonicalJson({
              'connected': saved.name,
              'tools': [
                for (final tool in _kernel.mcp.toolsFrom(saved.name)) tool.name,
              ],
            })
          : 'The user has signed in to $title, but it does not answer as it '
                'should: ${saved.error ?? 'no answer yet'}. It is tried again '
                'when it is used.',
      summary: saved.state == McpConnectionState.ready
          ? context.say('Connected: {name}', {'name': title})
          : context.say('Added, but not connected: {name}', {'name': title}),
    );
  }

  Future<McpServer> _signedIn(
    McpServer server,
    String title,
    CancelToken cancel,
  ) async {
    final mcp = _kernel.mcp;
    final ServiceSignIn signIn;
    final starting = mcp.startSignIn(server);
    try {
      signIn = await cancel.race(starting);
    } on CancelledException {
      // It goes on without us and would then wait for a browser.
      starting.then((late) => mcp.cancelSignIn(late.id)).ignore();
      rethrow;
    } on RuntimeRefusal catch (refusal) {
      throw _failure(title, refusal);
    }
    if (!mcp.showSignIn(signIn)) {
      mcp.cancelSignIn(signIn.id);
      throw const ToolFailure(
        'There is no screen here to sign in on. The user can do it in the '
        'FlutterClaw app, under Connectors.',
      );
    }
    final remove = cancel.onCancel((_) => mcp.cancelSignIn(signIn.id));
    try {
      return await cancel.race(mcp.finishSignIn(signIn.id));
    } on RuntimeRefusal catch (refusal) {
      throw _failure(title, refusal);
    } finally {
      remove();
    }
  }

  static ToolFailure _failure(String title, RuntimeRefusal refusal) =>
      ToolFailure(
        _why(SignInProblem.of(refusal), title, refusal),
        quotesOthers: SignInProblem.quotesService(refusal),
      );

  static String _why(
    SignInProblem? problem,
    String title,
    RuntimeRefusal refusal,
  ) => switch (problem) {
    SignInProblem.declined || SignInProblem.ended =>
      'The user has not finished the sign-in at $title. Do not start it again '
          'by yourself: ask them whether they still want it.',
    SignInProblem.notOffered =>
      '$title has no sign-in for apps. If it has keys (API keys or access '
          'tokens), the user can enter one in the app, under Connectors.',
    SignInProblem.unreachable =>
      '$title cannot be reached right now. ${refusal.detail ?? ''}'.trim(),
    _ => '$title did not accept the sign-in. ${refusal.detail ?? ''}'.trim(),
  };
}
