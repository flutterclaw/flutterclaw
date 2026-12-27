import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/catalog.dart';
import '../api/event.dart';
import '../api/host.dart';
import '../api/runtime.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../tools/net/address_guard.dart';
import '../tools/net/safe_http.dart';
import 'mcp_catalog.dart';
import 'mcp_connection.dart';
import 'mcp_names.dart';
import 'mcp_protocol.dart';
import 'mcp_settings.dart';
import 'mcp_tool.dart';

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
/// connections are made on first use, so a server nobody uses costs nothing.
final class LocalMcp implements McpService, McpToolSource {
  LocalMcp(this._kernel, {this._givenHttp});

  static const Duration _patience = Duration(seconds: 6);
  static const Duration _defaultTtl = Duration(minutes: 15);
  static const int _maxTools = 400;
  static const int _maxPages = 40;

  final Kernel _kernel;
  final SafeHttp? _givenHttp;
  late final SafeHttp _http =
      _givenHttp ??
      SafeHttp(userAgent: 'FlutterClaw/${_kernel.identity.version}');
  late final McpSettings _settings = McpSettings(_kernel);
  late final McpCatalog _catalog = McpCatalog(_kernel);

  final Map<String, _Link> _links = {};
  final CancelToken _life = CancelToken();
  StreamSubscription<RuntimeEvent>? _events;
  StreamSubscription<DeviceStatus>? _status;
  bool _wasOnline = true;

  /// Follows changes of the configuration and of the network. Everything else
  /// works without it.
  void start() {
    _wasOnline = _kernel.host.status.isOnline;
    _status ??= _kernel.host.statusChanges.listen(_onStatus);
    _events ??= _kernel.events.stream.listen((event) {
      if (event case CatalogChanged(catalog: Catalog.config)) _dropUnused();
    });
  }

  /// What failed without a network says nothing about the servers.
  void _onStatus(DeviceStatus status) {
    if (status.isOnline && !_wasOnline) {
      for (final link in _links.values) {
        link.failures = 0;
      }
    }
    _wasOnline = status.isOnline;
  }

  /// Ends all connections and stops requests that are under way.
  Future<void> stop() async {
    await _status?.cancel();
    _status = null;
    await _events?.cancel();
    _events = null;
    await Future.wait([
      for (final link in _links.values) link.connection.close(),
    ]);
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
  Future<McpServer> save(McpServer server, {String? credential}) async {
    final name = server.name;
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(name)) {
      throw invalid(
        'name',
        'The name may only contain lowercase letters, digits, - and _.',
      );
    }
    final problem = refusalOfUrl(server.url, isTrusted: true);
    if (problem != null) throw invalid('url', problem);
    final token = credential?.trim();
    if (token != null && !RegExp(r'^[\x21-\x7e]*$').hasMatch(token)) {
      throw invalid('credential', 'The token contains invalid characters.');
    }
    final before = _settings.find(name);
    final keepsToken =
        token == null && before != null && _settings.hasCredential(before);
    final willHaveToken =
        (token?.isNotEmpty ?? false) ||
        (keepsToken &&
            originOfServer(before.url) == originOfServer(server.url));
    if (willHaveToken &&
        server.url.isScheme('http') &&
        !isNearbyServer(server.url)) {
      throw invalid(
        'url',
        'A token may only be sent over https, or to a server in the local '
            'network.',
      );
    }
    await _kernel.config.patch({
      'mcp_servers': {
        name: {
          'url': '${server.url}',
          'enabled': server.isEnabled,
          'agents': server.agentIds?.toList(),
        },
      },
    });
    if (token != null && token.isNotEmpty) {
      await _settings.storeCredential(name, server.url, token);
    } else if (token != null || !willHaveToken) {
      await _settings.forgetCredential(name);
    }
    await _unlink(name);
    // Connecting announces the new state itself.
    if (server.isEnabled) {
      await _refreshQuietly(name);
    } else {
      _kernel.toolsChanged();
    }
    return _view(
      _settings.find(name) ?? (throw notFound('name', 'No server "$name".')),
    );
  }

  @override
  Future<void> remove(String name) async {
    if (_settings.find(name) == null) {
      throw notFound('name', 'No server "$name".');
    }
    await _unlink(name);
    await _kernel.config.patch({
      'mcp_servers': {name: null},
    });
    await _settings.forgetCredential(name);
    _catalog.forget(name);
    for (final rule in _kernel.store.rules.all()) {
      if (rule.scope.startsWith('mcp:$name:')) {
        _kernel.store.rules.remove(rule.id);
      }
    }
    _kernel.toolsChanged();
  }

  @override
  Future<McpServer> reconnect(String name) async {
    final server = _settings.find(name);
    if (server == null) throw notFound('name', 'No server "$name".');
    await _unlink(name);
    if (server.isEnabled) await _refreshQuietly(name);
    return _view(server);
  }

  // Tools

  @override
  List<Tool> toolsOf(String agentId) {
    final servers = [
      for (final server in _settings.servers)
        if (server.isEnabled) server,
    ];
    final known = {
      for (final server in servers)
        server.name:
            _catalog.of(server.name, server.url)?.tools ??
            const <McpToolDefinition>[],
    };
    // All servers take part, so that a name does not depend on who asks.
    final names = nameMcpTools({
      for (final MapEntry(:key, :value) in known.entries)
        key: value.map((tool) => tool.name),
    });
    return [
      for (final server in servers)
        if (server.agentIds?.contains(agentId) ?? true)
          for (final definition in known[server.name]!)
            _toolOf(server.name, definition, names[server.name]!),
    ];
  }

  final Map<String, McpTool> _tools = {};

  /// Tools are kept, because cleaning a schema again for every listing would be
  /// wasted work.
  McpTool _toolOf(
    String server,
    McpToolDefinition definition,
    Map<String, String> names,
  ) {
    final name = names[definition.name]!;
    final kept = _tools[name];
    if (kept != null &&
        kept.server == server &&
        identical(kept.definition, definition)) {
      return kept;
    }
    return _tools[name] = McpTool(
      name: name,
      server: server,
      definition: definition,
      kernel: _kernel,
      call: (arguments, {required cancel, onProgress}) => _call(
        server,
        definition,
        arguments,
        cancel: cancel,
        onProgress: onProgress,
      ),
    );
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
    final deadline = Completer<void>();
    final timer = Timer(_patience, deadline.complete);
    try {
      await cancel.race(Future.any([Future.wait(due), deadline.future]));
    } finally {
      timer.cancel();
    }
  }

  /// A list that is merely old waits until the phone has energy to spare; one
  /// that turned out to be wrong does not. Without a network nothing is asked,
  /// except of a server on this phone.
  bool _isWorthAsking(McpServer server, DateTime now) {
    if (!_kernel.host.status.isOnline && !_isOnThisPhone(server.url)) {
      return false;
    }
    final known = _catalog.of(server.name, server.url);
    if (known == null || known.isExpired) return true;
    return known.isStale(now) && _kernel.energy.state.limits.runsMaintenance;
  }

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
    try {
      final result = await link.connection.request(
        'tools/call',
        {'name': definition.name, 'arguments': arguments},
        headers: {
          'Mcp-Name': encodeHeaderValue(definition.name),
          ...parameterHeaders(definition.schema, arguments),
        },
        cancel: cancel,
        // The time limit of the tool comes first.
        timeout: const Duration(minutes: 6),
        onProgress: onProgress,
      );
      _setState(link, McpConnectionState.ready);
      return result;
    } on McpServerError catch (error) {
      // The tool is gone or has other arguments by now.
      if (error.code <= -32600) _catalog.expire(name);
      rethrow;
    } on McpLoginRequired catch (error) {
      _setState(link, McpConnectionState.needsLogin, error: error.message);
      rethrow;
    } on McpTransportError catch (error) {
      _setState(link, McpConnectionState.failed, error: error.message);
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

  Future<void> _refresh(McpServer server, _Link link) async {
    _setState(link, McpConnectionState.connecting);
    try {
      final stored = await _list(server, link);
      if (!identical(_links[server.name], link)) return;
      link.failures = 0;
      final isChanged = _catalog.save(server.name, stored);
      if (!_setState(link, McpConnectionState.ready) && isChanged) {
        _kernel.toolsChanged();
      }
    } on McpLoginRequired catch (error) {
      link.failed(_kernel.now);
      _setState(link, McpConnectionState.needsLogin, error: error.message);
    } on McpException catch (error) {
      link.failed(_kernel.now);
      _log.info('Listing the tools of ${server.name} failed: ${error.message}');
      _setState(link, McpConnectionState.failed, error: error.message);
    } on CancelledException {
      _setState(link, McpConnectionState.off);
    }
  }

  Future<StoredTools> _list(McpServer server, _Link link) async {
    final tools = <McpToolDefinition>[];
    final seen = <String>{};
    var ttl = _defaultTtl;
    String? cursor;
    for (var page = 0; page < _maxPages; page++) {
      final result = await link.connection.request('tools/list', {
        'cursor': ?cursor,
      }, cancel: _life);
      for (final json in result.objects('tools')) {
        final tool = McpToolDefinition(json);
        if (!tool.isUsable ||
            headerParameters(tool.schema) == null ||
            !seen.add(tool.name)) {
          _log.info('${server.name} offers a tool that cannot be used');
          continue;
        }
        if (tools.length < _maxTools) tools.add(tool);
      }
      if (result.integer('ttlMs') case final milliseconds?) {
        ttl = Duration(
          milliseconds: milliseconds.clamp(
            const Duration(minutes: 1).inMilliseconds,
            const Duration(days: 1).inMilliseconds,
          ),
        );
      }
      final next = result.text('nextCursor');
      if (next == null || next == cursor || tools.length >= _maxTools) break;
      cursor = next;
    }
    return StoredTools(
      url: '${server.url}',
      tools: tools,
      listedAt: _kernel.now,
      ttl: ttl,
    );
  }

  // Connections

  _Link _linkOf(McpServer server) {
    final known = _links[server.name];
    if (known != null && known.connection.url == server.url) return known;
    if (known != null) unawaited(known.connection.close());
    return _links[server.name] = _Link(
      McpConnection(
        url: server.url,
        http: _http,
        credential: () => _settings.credentialFor(server),
        appVersion: _kernel.identity.version,
        onToolsChanged: () => _catalog.expire(server.name),
      ),
    );
  }

  Future<void> _unlink(String name) async {
    final link = _links.remove(name);
    await link?.connection.close();
  }

  void _dropUnused() {
    final wanted = {
      for (final server in _settings.servers)
        if (server.isEnabled) server.name: server.url,
    };
    for (final MapEntry(:key, :value) in _links.entries.toList()) {
      if (wanted[key] != value.connection.url) unawaited(_unlink(key));
    }
  }

  /// Returns whether clients were told. They are not when a connection that is
  /// being checked again turns out as it was before.
  bool _setState(_Link link, McpConnectionState state, {String? error}) {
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
    final tools = _catalog.of(server.name, server.url)?.tools;
    return McpServer(
      name: server.name,
      url: server.url,
      isEnabled: server.isEnabled,
      agentIds: server.agentIds,
      hasCredential: _settings.hasCredential(server),
      state: server.isEnabled
          ? link?.state ?? McpConnectionState.off
          : McpConnectionState.off,
      toolCount: tools?.length ?? 0,
      error: link?.error,
    );
  }
}

final class _Link {
  _Link(this.connection);

  final McpConnection connection;
  McpConnectionState state = McpConnectionState.off;
  String? error;

  /// What clients were told last.
  (McpConnectionState, String?) shown = (McpConnectionState.off, null);

  /// The listing under way.
  Future<void>? refresh;
  int failures = 0;
  DateTime? _failedAt;

  void failed(DateTime now) {
    failures++;
    _failedAt = now;
  }

  /// Whether to leave the server alone after failures: one minute after the
  /// first, longer after each, half an hour at most.
  bool isResting(DateTime now) {
    final failedAt = _failedAt;
    if (failures == 0 || failedAt == null) return false;
    final minutes = failures > 5 ? 30 : 1 << (failures - 1);
    return now.difference(failedAt) < Duration(minutes: minutes);
  }
}
