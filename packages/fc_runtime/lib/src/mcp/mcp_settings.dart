import 'package:fc_core/fc_core.dart';

import '../api/catalog.dart';
import '../kernel/kernel.dart';
import '../tools/net/address_guard.dart';

/// The servers in the configuration, and their tokens in the keychain.
///
/// A token belongs to one server. Its origin is stored next to it, so that a
/// change of the address behind our back does not hand it to another server.
final class McpSettings {
  const McpSettings(this._kernel);

  final Kernel _kernel;

  /// All servers, by name.
  List<McpServer> get servers {
    final config = asJsonMap(_kernel.config.value('mcp_servers')) ?? const {};
    final found = <McpServer>[];
    for (final name in config.keys.toList()..sort()) {
      final entry = config.object(name);
      final url = Uri.tryParse(entry?.str('url') ?? '');
      if (entry == null || url == null || url.host.isEmpty) continue;
      found.add(
        McpServer(
          name: name,
          url: url,
          isEnabled: entry['enabled'] != false,
          agentIds: entry['agents'] == null
              ? null
              : entry.strings('agents').toSet(),
        ),
      );
    }
    return found;
  }

  McpServer? find(String name) =>
      servers.where((server) => server.name == name).firstOrNull;

  static String _secretOf(String name) => 'mcp_token_$name';

  static String _originKeyOf(String name) => 'mcp.origin.$name';

  bool hasCredential(McpServer server) =>
      _kernel.storage.read(_originKeyOf(server.name)) ==
      originOfServer(server.url);

  Future<String?> credentialFor(McpServer server) async => hasCredential(server)
      ? await _kernel.host.secrets.read(_secretOf(server.name))
      : null;

  /// Headers version 1 sent with every request, such as a key under a name of its
  /// own. They are the token of such a server, and are kept like one.
  Future<Map<String, String>> headersFor(McpServer server) async {
    if (!hasCredential(server)) return const {};
    final stored = await _kernel.host.secrets.read(_headersOf(server.name));
    return {
      for (final MapEntry(:key, :value)
          in (tryDecodeJsonObject(stored) ?? const {}).entries)
        if (value is String) key: value,
    };
  }

  static String _headersOf(String name) => 'mcp_headers_$name';

  Future<void> forgetCredential(String name) async {
    _kernel.storage.write(_originKeyOf(name), null);
    await _kernel.host.secrets.delete(_secretOf(name));
    await _kernel.host.secrets.delete(_headersOf(name));
  }

  Future<void> storeCredential(String name, Uri url, String token) async {
    final before = _kernel.storage.read(_originKeyOf(name));
    // If the app dies in between, the token must not belong to the old address.
    _kernel.storage.write(_originKeyOf(name), null);
    if (before != originOfServer(url)) {
      await _kernel.host.secrets.delete(_headersOf(name));
    }
    await _kernel.host.secrets.write(_secretOf(name), token);
    _kernel.storage.write(_originKeyOf(name), originOfServer(url));
  }
}

String originOfServer(Uri url) => '${url.scheme}://${url.host}:${url.port}';

/// Whether the spelling of the address says it is a server at home, where
/// certificates are rare.
bool isNearbyServer(Uri url) =>
    refusalOfUrl(url) != null || isLocalLiteral(url);
