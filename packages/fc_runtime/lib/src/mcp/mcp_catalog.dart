import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../kernel/kernel.dart';
import '../tools/net/shown_address.dart';
import 'mcp_resources.dart';
import 'mcp_tool.dart';

/// The tools of a server as they were last listed.
///
/// They are stored, so that a frozen conversation finds its tools after a
/// restart without waiting for the network.
final class StoredTools {
  StoredTools({
    required this.identity,
    required this.tools,
    required this.listedAt,
    required this.ttl,
    this.hasResources = false,
  });

  /// `McpSettings.identityOf` the server that has them.
  final String identity;
  final List<McpToolDefinition> tools;

  /// Whether there is more to read there than what the tools return.
  final bool hasResources;

  /// The [tools], and ours for the rest. One of the server with its name does
  /// the same.
  late final List<McpToolDefinition> offered = [
    ...tools,
    if (hasResources && !tools.any((tool) => tool.name == readResource.name))
      readResource,
  ];
  final DateTime listedAt;

  /// How long the list counts as fresh.
  final Duration ttl;

  /// Whether the server itself showed that the list is wrong by now.
  bool get isExpired => ttl.isNegative;

  bool isStale(DateTime now) =>
      now.difference(listedAt) > ttl || now.isBefore(listedAt);
}

/// What is known about the servers without asking them.
final class McpCatalog {
  McpCatalog(this._kernel);

  static const String _prefix = 'mcp.tools.';
  static const String _loginPrefix = 'mcp.wants_login.';

  final Kernel _kernel;
  final Map<String, StoredTools> _cache = {};

  /// The known tools of [server]; null when they were never listed. Those of
  /// another address or program are not used.
  StoredTools? of(String server, String identity) {
    final known = _cache[server] ?? _read(server);
    if (known == null || known.identity != identity) return null;
    return _cache[server] = known;
  }

  /// Returns whether the list differs from the one before.
  bool save(String server, StoredTools tools) {
    final before = of(server, tools.identity);
    _cache[server] = tools;
    final definitions = [for (final tool in tools.tools) tool.json];
    _kernel.storage.write(
      '$_prefix$server',
      jsonEncode({
        'url': tools.identity,
        'listed_at': tools.listedAt.toIso8601String(),
        'ttl_ms': tools.ttl.inMilliseconds,
        'tools': definitions,
        if (tools.hasResources) 'resources': true,
      }),
    );
    return before == null ||
        before.hasResources != tools.hasResources ||
        canonicalJson([for (final tool in before.tools) tool.json]) !=
            canonicalJson(definitions);
  }

  /// Makes the next look at [server] list its tools again.
  void expire(String server) {
    final known = _cache[server];
    if (known == null) return;
    _cache[server] = StoredTools(
      identity: known.identity,
      tools: known.tools,
      hasResources: known.hasResources,
      listedAt: known.listedAt,
      ttl: const Duration(microseconds: -1),
    );
  }

  void forget(String server) {
    _cache.remove(server);
    _kernel.storage.write('$_prefix$server', null);
    _kernel.storage.write('$_loginPrefix$server', null);
  }

  /// Whether [server] wanted a login that it did not get when it was asked last.
  /// It is stored, because its tools are still known after a restart, and alone
  /// they would look as if it worked.
  bool wantsLogin(String server, String identity) =>
      _kernel.storage.read('$_loginPrefix$server') == identity;

  void noteLogin(String server, String identity, {required bool isWanted}) {
    if (wantsLogin(server, identity) == isWanted) return;
    _kernel.storage.write('$_loginPrefix$server', isWanted ? identity : null);
  }

  /// Takes keys out of the addresses that lists were stored with. Those that are
  /// [current] stay, because their server still has them.
  void hideKeys({required Set<String> current}) {
    for (final MapEntry(:key, :value)
        in _kernel.storage.readAll(_prefix).entries) {
      final json = tryDecodeJsonObject(value);
      final identity = json?.str('url') ?? '';
      if (!identity.startsWith(RegExp('https?://')) ||
          current.contains(identity)) {
        continue;
      }
      final url = Uri.tryParse(identity);
      if (url == null || shownAddress(url) == url) continue;
      _cache.remove(key.substring(_prefix.length));
      _kernel.store.erasing(
        () => _kernel.storage.write(
          key,
          jsonEncode({...json!, 'url': '${shownAddress(url)}'}),
        ),
      );
    }
  }

  StoredTools? _read(String server) {
    final json = tryDecodeJsonObject(
      _kernel.storage.read('$_prefix$server') ?? '',
    );
    final listedAt = DateTime.tryParse(json?.str('listed_at') ?? '');
    if (json == null || listedAt == null) return null;
    return StoredTools(
      identity: json.str('url') ?? '',
      tools: [
        for (final tool in json.objects('tools')) McpToolDefinition(tool),
      ],
      hasResources: json.flag('resources'),
      listedAt: listedAt,
      ttl: Duration(milliseconds: json.integer('ttl_ms') ?? 0),
    );
  }
}
