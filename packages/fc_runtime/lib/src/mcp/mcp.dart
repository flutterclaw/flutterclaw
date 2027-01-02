import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/mcp_server.dart';
import '../api/runtime.dart';
import '../api/service_sign_in.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../tools/net/address_guard.dart';
import '../tools/net/safe_http.dart';
import 'connectors.dart';
import 'mcp_catalog.dart';
import 'mcp_connection.dart';
import 'mcp_link.dart';
import 'mcp_listing.dart';
import 'mcp_moved_routines.dart';
import 'mcp_peek.dart';
import 'mcp_process.dart';
import 'mcp_protocol.dart';
import 'mcp_resources.dart';
import 'mcp_sandbox.dart';
import 'mcp_server_check.dart';
import 'mcp_settings.dart';
import 'mcp_tool.dart';
import 'mcp_tools.dart';
import 'mcp_watch.dart';
import 'registered_app.dart';
import 'sign_in/mcp_grant.dart';
import 'sign_in/mcp_logins.dart';

final Logger _log = Logger('fc.mcp');

/// Where the tool registry gets the tools of MCP servers from.
abstract interface class McpToolSource {
  /// The tools known for an agent. Uses no network.
  List<Tool> toolsOf(String agentId);

  /// Lists the tools of servers that were not asked yet or long ago. Waits a
  /// few seconds at most; slower servers show up the next time.
  Future<void> prepare(String agentId, CancelToken cancel);
}

/// The MCP servers the user added.
///
/// The servers are read from the configuration whenever they are needed, and
/// connections are made on first use, so a server nobody uses costs nothing. The
/// same goes for those that are programs: they start on first use.
final class LocalMcp implements McpService, McpToolSource {
  /// What is given by name is for tests.
  LocalMcp(
    this._kernel, {
    this._givenHttp,
    this._appFor = _registeredFor,
    this._pause = Future<void>.delayed,
  });

  static RegisteredApp? _registeredFor(McpServer server) =>
      switch (Connector.of(server)?.app) {
        final app? when app.id.isNotEmpty => app,
        _ => null,
      };

  static const Duration _patience = Duration(seconds: 6);

  final Kernel _kernel;
  final SafeHttp? _givenHttp;
  final RegisteredApp? Function(McpServer server) _appFor;
  final Future<void> Function(Duration) _pause;
  late final SafeHttp _http =
      _givenHttp ??
      SafeHttp(userAgent: 'FlutterClaw/${_kernel.identity.version}');
  late final McpSettings _settings = McpSettings(_kernel);
  late final McpLogins _logins = McpLogins(
    _kernel,
    _settings,
    _http,
    appFor: _appFor,
    pause: _pause,
  );
  late final McpCatalog _catalog = McpCatalog(_kernel);
  late final McpSandbox _sandbox = McpSandbox(_kernel, _settings);
  late final McpMovedRoutines _movedRoutines = McpMovedRoutines(_kernel);
  late final McpTools _tools = McpTools(_kernel, _settings, _catalog, _call);

  final Map<String, McpLink> _links = {};
  final CancelToken _life = CancelToken();
  late final McpWatch _watch = McpWatch(
    _kernel,
    hasLinux: () => _sandbox.isReady,
    onConfig: _dropUnused,
    onLinux: _onLinux,
    onOnline: _forgive,
    onRest: () => unawaited(_sandbox.rest()),
  );

  /// Follows changes of the configuration and of the network. Everything else
  /// works without it.
  void start() {
    _watch.start();
    // 2.0.0 may have asked them before it knew of the routines.
    for (final server in _settings.servers) {
      if (_known(server) != null) {
        _movedRoutines.allow(server, _tools.of([server]));
      }
    }
    _hiding = _hideKeys();
  }

  Future<void>? _hiding;

  Future<void> _hideKeys() async {
    if (!await _settings.addresses.hideKeys()) {
      _log.warning('A key in an address stays in the settings');
    }
    try {
      _catalog.hideKeys(
        current: {
          for (final server in _settings.servers) _settings.identityOf(server),
        },
      );
    } on Object catch (error) {
      _log.warning('A key stays in a list of tools: ${error.runtimeType}');
    }
  }

  void _onLinux(bool isReady) {
    if (isReady) _forgive();
    _kernel.toolsChanged();
    if (isReady) _learnPrograms();
  }

  /// What failed before says nothing about the servers any more.
  void _forgive() {
    for (final link in _links.values) {
      link.failures = 0;
      if (link.client case final McpProcess process) process.forgive();
    }
  }

  /// Asks the programs that waited for Linux for their tools.
  void _learnPrograms() {
    for (final server in _settings.servers) {
      if (server.program != null &&
          server.isEnabled &&
          _isWorthAsking(server, _kernel.now)) {
        unawaited(_refreshQuietly(server.name));
      }
    }
  }

  /// Ends all connections and stops requests that are under way.
  Future<void> stop() async {
    await _watch.stop();
    await _hiding;
    await _logins.close();
    await Future.wait([for (final link in _links.values) link.client.close()]);
    _links.clear();
    _life.cancel('The app is closing.');
    _http.close();
  }

  // Servers

  @override
  List<McpServer> get servers => [
    for (final entry in _settings.servers) _view(entry),
  ];

  @override
  Future<McpServer> save(
    McpServer server, {
    String? credential,
    Map<String, String> headers = const {},
  }) => _save(server.name, () => server, credential, headers);

  /// [wish] is asked once nobody else changes a server.
  Future<McpServer> _save(
    String name,
    McpServer Function() wish,
    String? credential,
    Map<String, String> headers, {
    McpGrant? grant,
  }) async {
    checkServerName(name);
    final server = await _settings.lock.run(() async {
      final server = wish();
      final before = _settings.find(name);
      final hadLogin =
          before != null &&
          (_settings.hasCredential(before) ||
              _logins.of(before) != McpSignIn.none);
      await (server.url == null
          ? _storeChoices(server, credential)
          : _store(server, credential, headers));
      if (grant != null) await _logins.grants.keep(name, grant);
      if (server.url != null && (credential != null || headers.isNotEmpty)) {
        final isOut = (credential?.trim().isEmpty ?? false) && grant == null;
        _catalog.noteLogin(
          name,
          _settings.identityOf(_required(name)),
          isWanted: isOut && hadLogin,
        );
      }
      return server;
    });
    if (server.url == null) {
      if (!server.isEnabled) await _unlink(name);
      _learn(name);
      return _view(_required(name));
    }
    await _unlink(name);
    // Connecting announces the new state itself.
    if (server.isEnabled) {
      await _refreshQuietly(name);
    } else {
      _kernel.toolsChanged();
    }
    return _view(_required(name));
  }

  Future<void> _store(
    McpServer server,
    String? credential,
    Map<String, String> headers,
  ) async {
    final name = server.name;
    final url = server.url!;
    final problem = refusalOfUrl(url, isTrusted: true);
    if (problem != null) throw invalid('url', problem);
    final token = credential?.trim();
    if (token != null && !RegExp(r'^[\x21-\x7e]*$').hasMatch(token)) {
      throw invalid('credential', 'The token contains invalid characters.');
    }
    checkHeaders(headers);
    final before = _settings.find(name);
    final isSame = _isSame(before, server);
    final willHaveToken =
        (token?.isNotEmpty ?? false) ||
        (token == null && isSame && _settings.hasCredential(before!));
    final allHeaders = {
      if (isSame) ...await _settings.headersFor(before!),
      for (final MapEntry(:key, :value) in headers.entries)
        key.toLowerCase(): value.trim(),
    }..removeWhere((_, value) => value.isEmpty);
    final (:change, :shown) = await _settings.changeTo(
      server,
      before,
      token: token,
      keepsToken: willHaveToken,
      headers: headers.isNotEmpty || !isSame ? allHeaders : null,
    );
    await change.around(
      () => _kernel.config.patch({
        'mcp_servers': {
          name: {
            for (final key in programKeys) key: null,
            'url': '$shown',
            'title': server.title,
            'enabled': server.isEnabled,
            'agents': server.agentIds?.toList(),
          },
        },
      }),
    );
    // A key that was given by hand takes the place of a sign-in.
    if (token != null) await _logins.grants.forget(name);
    if (isSame) return;
    // It must not run any more when its files are deleted.
    if (before?.program != null) await _unlink(name);
    await _forgetOther(name, before);
  }

  @override
  Future<List<String>> peek(Uri url, {CancelToken? cancel}) =>
      (cancel ?? CancelToken.never).race(
        peekAt(url, _http, _kernel, cancel: _life),
      );

  static bool _isSame(McpServer? before, McpServer server) =>
      before != null &&
      McpSettings.originOf(before) == McpSettings.originOf(server);

  /// Another server has taken the place of [before]. It gets nothing of it. What
  /// was allowed to a routine has no effect any more, and stays to say so.
  Future<void> _forgetOther(String name, McpServer? before) async {
    if (before == null) return;
    await _logins.grants.forget(name);
    if (before.program != null) await _sandbox.forget(name);
    _forgetRules(name, andOfRoutines: false);
  }

  void _forgetRules(String name, {bool andOfRoutines = true}) {
    _movedRoutines.forget(name);
    for (final rule in _kernel.store.rules.all()) {
      if (rule.routineId != null && !andOfRoutines) continue;
      if (rule.scope.startsWith('mcp:$name:')) {
        _kernel.store.rules.remove(rule.id);
      }
    }
  }

  /// What anybody who may change settings can change about a program.
  Future<void> _storeChoices(McpServer server, String? credential) async {
    final name = server.name;
    if (credential != null) {
      throw invalid(
        'credential',
        'The variables of a program are only changed in the app on the phone.',
      );
    }
    final before = _settings.find(name);
    if (before?.program == null || !before!.program!.isSame(server.program!)) {
      throw invalid(
        'command',
        'A server that is started by a command is only added or changed in the '
            'app on the phone.',
      );
    }
    await _kernel.config.patch({
      'mcp_servers': {
        name: {
          'title': server.title,
          'enabled': server.isEnabled,
          'agents': server.agentIds?.toList(),
        },
      },
    });
  }

  @override
  Future<McpServer> saveProgram(
    McpServer server, {
    Map<String, String> values = const {},
  }) async {
    final name = server.name;
    checkServerName(name);
    checkProgram(server.program!, values);
    await _unlink(name);
    await _settings.lock.run(() async {
      final before = _settings.find(name);
      // First, because it can fail: the program must not find these files.
      if (!_isSame(before, server)) await _forgetOther(name, before);
      await _settings.storeProgram(server, values);
    });
    _learn(name);
    return _view(_required(name));
  }

  /// Finds out in the background what a program offers, if that is not known.
  void _learn(String name) {
    final server = _required(name);
    _kernel.toolsChanged();
    if (server.isEnabled &&
        _settings.isAllowed(server) &&
        _sandbox.isReady &&
        _known(server) == null) {
      unawaited(_refreshQuietly(name));
    }
  }

  @override
  Future<String> programOutput(String name) async {
    final server = _required(name);
    if (server.program == null || !_settings.isAllowed(server)) return '';
    var output = await _sandbox.outputOf(name);
    final values = await _settings.environmentOf(server) ?? const {};
    for (final value in values.values) {
      if (value.length >= 4) output = output.replaceAll(value, '[redacted]');
    }
    return redactSecrets(output);
  }

  McpServer _required(String name) =>
      _settings.find(name) ?? (throw notFound('name', 'No server "$name".'));

  StoredTools? _known(McpServer server) =>
      _catalog.of(server.name, _settings.identityOf(server));

  @override
  Future<void> remove(String name) async {
    _required(name);
    await _unlink(name);
    await _settings.lock.run(() async {
      final server = _required(name);
      // First, because it can fail and be repeated: the next server with this
      // name must not find the files of this one.
      if (server.program != null) await _sandbox.forget(name);
      await _kernel.config.patch({
        'mcp_servers': {name: null},
      });
      await _logins.grants.forget(name);
      await _settings.forget(name);
      _catalog.forget(name);
      _forgetRules(name);
    });
    _kernel.toolsChanged();
  }

  @override
  Future<McpServer> removeCredential(String name) async {
    return _save(name, () => _required(name), '', const {});
  }

  @override
  Future<ServiceSignIn> startSignIn(McpServer server) => _logins.start(server);

  @override
  Future<McpServer> finishSignIn(String id, {Uri? redirect}) async {
    if (redirect != null) _logins.take(id, redirect);
    return _finishing[id] ??= _finishSignIn(id).whenComplete(() {
      // Without a result, because the future would wait for itself.
      _finishing.remove(id);
    });
  }

  /// Everybody who waits for the same sign-in gets the same server.
  final Map<String, Future<McpServer>> _finishing = {};

  Future<McpServer> _finishSignIn(String id) async {
    final (:server, :grant) = await _logins.finish(id);
    return _save(
      server.name,
      () {
        final now = _settings.find(server.name);
        return (_isSame(now, server) ? now! : server).copyWith(isEnabled: true);
      },
      '',
      const {},
      grant: grant,
    );
  }

  @override
  void cancelSignIn(String id) => _logins.cancel(id);

  @override
  Stream<ServiceSignIn> get signInsToShow => _logins.toShow;

  @override
  bool showSignIn(ServiceSignIn signIn) => _logins.show(signIn);

  @override
  Future<McpServer> reconnect(String name) async {
    final server = _required(name);
    await _unlink(name);
    if (server.program == null) {
      if (server.isEnabled) await _refreshQuietly(name);
    } else if (server.isEnabled && _isRunnable(server)) {
      _linkOf(server, looksForNew: true);
      // Nobody waits longer: a download can take minutes.
      await _within(_refreshQuietly(name), _life);
    }
    return _view(server);
  }

  // Tools

  @override
  List<Tool> toolsOf(String agentId) => _tools.of([
    for (final server in _settings.servers)
      if (server.isEnabled && (server.agentIds?.contains(agentId) ?? true))
        server,
  ]);

  @override
  List<ToolDescriptor> toolsFrom(String name) {
    final server = _required(name);
    return [
      for (final tool in _tools.of([server])) tool.descriptor,
    ];
  }

  @override
  Future<void> prepare(String agentId, CancelToken cancel) async {
    final now = _kernel.now;
    final due = [
      for (final server in _settings.servers)
        if (server.isEnabled &&
            (server.agentIds?.contains(agentId) ?? true) &&
            _isWorthAsking(server, now) &&
            !(_links[server.name]?.isResting(now) ?? false))
          _refreshQuietly(server.name),
    ];
    if (due.isEmpty) return;
    await _within(Future.wait(due), cancel);
  }

  /// Waits for [work], but not longer than a person would.
  static Future<void> _within(Future<void> work, CancelToken cancel) async {
    final deadline = Completer<void>();
    final timer = Timer(_patience, deadline.complete);
    try {
      await cancel.race(Future.any([work, deadline.future]));
    } finally {
      timer.cancel();
    }
  }

  /// A list that is merely old waits until the phone has energy to spare; one
  /// that turned out to be wrong does not. Without a network nothing is asked,
  /// except of a server on this phone.
  ///
  /// The list of a program is never old: starting it costs more than an answer
  /// is worth, so it is asked again when it runs anyway.
  bool _isWorthAsking(McpServer server, DateTime now) {
    final url = server.url;
    if (url == null && !_isRunnable(server)) return false;
    // Only the user can change that.
    if (_logins.of(server) == McpSignIn.ended) return false;
    final known = _known(server);
    final needsNetwork = url == null ? known == null : !_isOnThisPhone(url);
    if (needsNetwork && !_kernel.host.status.isOnline) return false;
    if (known == null || known.isExpired) return true;
    if (url == null) return false;
    return known.isStale(now) && _kernel.energy.state.limits.runsMaintenance;
  }

  bool _isRunnable(McpServer server) =>
      _sandbox.isReady && _settings.isAllowed(server);

  static bool _isOnThisPhone(Uri url) =>
      url.host == 'localhost' ||
      (InternetAddress.tryParse(url.host)?.isLoopback ?? false);

  Future<JsonMap> _call(
    String name,
    McpToolDefinition definition,
    JsonMap arguments, {
    required CancelToken cancel,
    required void Function(JsonMap progress)? onProgress,
  }) async {
    final server = _settings.find(name);
    if (server == null || !server.isEnabled) {
      throw McpTransportError(
        'The server $name is turned off.',
        wasExecuted: false,
      );
    }
    final link = _linkOf(server);
    final isOurs = identical(definition, readResource);
    try {
      // The time limit of the tool comes first.
      const timeout = Duration(minutes: 6);
      final result = isOurs
          ? await readResources(
              link.client,
              arguments,
              cancel: cancel,
              timeout: timeout,
            )
          : await link.client.request(
              'tools/call',
              {'name': definition.name, 'arguments': arguments},
              headers: {
                'Mcp-Name': encodeHeaderValue(definition.name),
                ...parameterHeaders(definition.schema, arguments),
              },
              cancel: cancel,
              timeout: timeout,
              onProgress: onProgress,
            );
      _catalog.noteLogin(name, link.identity, isWanted: false);
      _setState(link, McpConnectionState.ready);
      // It runs now, so its list costs nothing.
      if (server.program != null &&
          (_known(server)?.isStale(_kernel.now) ?? true)) {
        unawaited(_refreshQuietly(name));
      }
      return result;
    } on McpServerError catch (error) {
      // The tool is gone or has other arguments by now. For a file, the same
      // errors mean that there is no such file.
      if (error.code <= -32600 && !isOurs) _catalog.expire(name);
      rethrow;
    } on McpLoginRequired catch (error) {
      if (!error.isForMore || !_logins.isThere(server)) {
        _needsLogin(name, link, error);
        rethrow;
      }
      // The service has looked at the login and knows it.
      _catalog.noteLogin(name, link.identity, isWanted: false);
      _setState(link, McpConnectionState.ready);
      throw await _logins.missing(server, error);
    } on McpTransportError catch (error) {
      if (!isOurs && error.isRefusal) {
        _setState(link, McpConnectionState.ready);
      } else {
        _setState(link, McpConnectionState.failed, error: error.message);
      }
      rethrow;
    }
  }

  /// Lists the tools of a server. Failures end up in its state.
  Future<void> _refreshQuietly(String name) {
    final server = _settings.find(name);
    if (server == null) return Future.value();
    final link = _linkOf(server);
    return link.refresh ??= _refresh(
      server,
      link,
    ).whenComplete(() => link.refresh = null);
  }

  Future<void> _refresh(McpServer server, McpLink link) async {
    _setState(link, McpConnectionState.connecting);
    try {
      final stored = await listTools(
        link.client,
        identity: link.identity,
        name: server.name,
        now: _kernel.now,
        cancel: _life,
      );
      if (!identical(_links[server.name], link)) return;
      link.failures = 0;
      _catalog.noteLogin(server.name, link.identity, isWanted: false);
      final isChanged = _catalog.save(server.name, stored);
      _movedRoutines.allow(server, _tools.of([server]));
      if (!_setState(link, McpConnectionState.ready) && isChanged) {
        _kernel.toolsChanged();
      }
    } on McpLoginRequired catch (error) {
      link.failed(_kernel.now);
      _needsLogin(server.name, link, error);
    } on McpException catch (error) {
      link.failed(_kernel.now);
      _log.info('Listing the tools of ${server.name} failed: ${error.message}');
      _setState(link, McpConnectionState.failed, error: error.message);
    } on CancelledException {
      _setState(link, McpConnectionState.off);
    }
  }

  void _needsLogin(String name, McpLink link, McpLoginRequired error) {
    _logins.wants(name, error);
    _catalog.noteLogin(name, link.identity, isWanted: true);
    _setState(link, McpConnectionState.needsLogin, error: error.message);
  }

  // Connections

  /// [looksForNew] is for a program that is started anew.
  McpLink _linkOf(McpServer server, {bool looksForNew = false}) {
    final identity = _settings.identityOf(server);
    final known = _links[server.name];
    if (known != null && known.identity == identity) return known;
    if (known != null) unawaited(known.client.close());
    void onToolsChanged() => _catalog.expire(server.name);
    late final McpLink link;
    link = McpLink(switch (server.url) {
      final url? => McpConnection(
        url: url,
        http: _http,
        address: () => _settings.addresses.of(server),
        credentials: () => _logins.headersFor(server),
        renew: (refused) => _logins.renew(server, refused),
        appVersion: _kernel.identity.version,
        onToolsChanged: onToolsChanged,
      ),
      null => McpProcess(
        server,
        sandbox: _sandbox,
        clock: _kernel.clock,
        appVersion: _kernel.identity.version,
        onToolsChanged: onToolsChanged,
        onStep: (step) => _setStep(link, step),
        looksForNew: looksForNew,
      ),
    }, identity);
    return _links[server.name] = link;
  }

  /// Tells the page what a program does that nobody has used yet. Later starts
  /// are short and are no news.
  void _setStep(McpLink link, McpStep? step) {
    link.step = step;
    if (link.refresh != null && step != null && !_life.isCancelled) {
      _kernel.toolsChanged();
    }
  }

  Future<void> _unlink(String name) async {
    final link = _links.remove(name);
    await link?.client.close();
  }

  void _dropUnused() {
    final wanted = {
      for (final server in _settings.servers)
        if (server.isEnabled) server.name: _settings.identityOf(server),
    };
    for (final MapEntry(:key, :value) in _links.entries.toList()) {
      if (wanted[key] != value.identity) unawaited(_unlink(key));
    }
  }

  /// Returns whether clients were told. They are not when a connection that is
  /// being checked again turns out as it was before.
  bool _setState(McpLink link, McpConnectionState state, {String? error}) {
    link
      ..state = state
      ..error = error;
    if (state == McpConnectionState.connecting ||
        _life.isCancelled ||
        link.shown == (state, error)) {
      return false;
    }
    link.shown = (state, error);
    _kernel.toolsChanged();
    return true;
  }

  // Configuration

  McpServer _view(McpServer server) {
    final link = _links[server.name];
    final tools = _known(server)?.offered;
    final signIn = _logins.of(server);
    final state = !server.isEnabled
        ? McpConnectionState.off
        : signIn == McpSignIn.ended
        ? McpConnectionState.needsLogin
        : server.program == null
        ? _stateOfAddress(server, link)
        : _stateOfProgram(server, link);
    return server.copyWith(
      hasCredential: _settings.hasCredential(server),
      signIn: signIn,
      wantsMore: _logins.needsMore(server),
      state: state,
      toolCount: tools?.length ?? 0,
      error: () => link?.error,
      step: () => state == McpConnectionState.connecting ? link?.step : null,
    );
  }

  McpConnectionState _stateOfAddress(McpServer server, McpLink? link) {
    final state = link?.state ?? McpConnectionState.off;
    return state == McpConnectionState.off &&
            _catalog.wantsLogin(server.name, _settings.identityOf(server))
        ? McpConnectionState.needsLogin
        : _orReady(server, state);
  }

  /// Before its first request since the app has started, or after one that was
  /// stopped, a server is as it was when it listed its tools.
  McpConnectionState _orReady(McpServer server, McpConnectionState state) =>
      state == McpConnectionState.off && _known(server) != null
      ? McpConnectionState.ready
      : state;

  McpConnectionState _stateOfProgram(McpServer server, McpLink? link) {
    if (!_settings.isAllowed(server)) return McpConnectionState.needsConsent;
    if (!_sandbox.isReady) return McpConnectionState.needsLinux;
    return _orReady(server, link?.state ?? McpConnectionState.off);
  }
}
