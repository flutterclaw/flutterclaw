import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../api/mcp_server.dart';
import '../kernel/kernel.dart';
import '../tools/net/address_guard.dart';
import '../tools/net/shown_address.dart';
import '../tools/text_window.dart';
import 'mcp_program_kind.dart';

/// The settings of a server that decide what runs on the phone.
const List<String> programKeys = ['command', 'args', 'env', 'workspace'];

/// The servers in the configuration, and their secrets in the keychain.
///
/// A token belongs to one server. Its origin is stored next to it, so that a
/// change of the address behind our back does not hand it to another server.
///
/// In the same way a program may only run as the owner has allowed it on this
/// phone: the keychain has the fingerprint of what they saw together with the
/// values of its variables. A configuration that came from elsewhere, such as a
/// backup, therefore starts nothing by itself.
final class McpSettings {
  const McpSettings(this._kernel);

  final Kernel _kernel;

  JsonMap? _entryOf(String name) =>
      asJsonMap(_kernel.config.value('mcp_servers'))?.object(name);

  /// All servers, by name.
  List<McpServer> get servers {
    final config = asJsonMap(_kernel.config.value('mcp_servers')) ?? const {};
    return [
      for (final name in config.keys.toList()..sort())
        if (config.object(name) case final entry?) ?_read(name, entry),
    ];
  }

  McpServer? _read(String name, JsonMap entry) {
    final isEnabled = entry['enabled'] != false;
    final title = oneLine(entry.text('title') ?? '', 60);
    final agentIds = entry['agents'] == null
        ? null
        : entry.strings('agents').toSet();
    final url = Uri.tryParse(entry.str('url') ?? '');
    if (url != null && url.host.isNotEmpty) {
      return McpServer(
        name: name,
        url: url,
        title: title.isEmpty ? null : title,
        headers: _headersOf(name, url),
        isEnabled: isEnabled,
        agentIds: agentIds,
      );
    }
    final command = entry.text('command');
    if (command == null) return null;
    final variables = entry.object('env') ?? const {};
    return McpServer.program(
      name: name,
      title: title.isEmpty ? null : title,
      program: McpProgram(
        command: command,
        arguments: [for (final item in entry.list('args')) '$item'],
        variables: variables.keys.toSet(),
        missing: {
          for (final MapEntry(:key, :value) in variables.entries)
            if (value == null || value == '') key,
        },
        workspaceOf: entry.text('workspace'),
      ),
      isEnabled: isEnabled,
      agentIds: agentIds,
    );
  }

  McpServer? find(String name) =>
      servers.where((server) => server.name == name).firstOrNull;

  /// What tells [server] from another one with the same name: its address, or
  /// what is started.
  String identityOf(McpServer server) => switch (server.url) {
    final url? => '$url',
    null => _programIdentity(_entryOf(server.name) ?? const {}),
  };

  /// Whose tools [server] has: a host, or a program. Secrets, files and
  /// permissions belong to it, and not to whatever has the same name later.
  static String originOf(McpServer server) => switch (server.url) {
    final url? => originOfServer(url),
    null => 'program:${McpProgramKind.of(server.program!).source}',
  };

  static String _secretOf(String name) => 'mcp_token_$name';

  /// The keychain entry with the consent for the program [name] and the values
  /// of its variables.
  static String programSecretOf(String name) => '$_programSecret$name';

  static String _originKeyOf(String name) => 'mcp.origin.$name';

  // Tokens

  bool hasCredential(McpServer server) => switch (server.url) {
    final url? =>
      _kernel.storage.read(_originKeyOf(server.name)) == originOfServer(url),
    null =>
      server.program!.variables.isNotEmpty &&
          (isAllowed(server) ||
              _kernel.storage.read(_originKeyOf(server.name)) ==
                  '$_waiting${identityOf(server)}'),
  };

  /// The headers with secrets for a request to [server].
  Future<Map<String, String>> credentialsFor(McpServer server) async {
    final token = hasCredential(server)
        ? await _kernel.host.secrets.read(_secretOf(server.name))
        : null;
    return {
      ...await headersFor(server),
      if (token != null) 'authorization': 'Bearer $token',
    };
  }

  Future<void> forget(String name) async {
    await _kernel.host.secrets.delete(addressSecretOf(name));
    await storeHeaders(name, null, const {});
    await forgetCredential(name);
  }

  Future<void> forgetCredential(String name) async {
    _kernel.storage.write(_originKeyOf(name), null);
    await _kernel.host.secrets.delete(_secretOf(name));
    await _kernel.host.secrets.delete(programSecretOf(name));
  }

  Future<void> storeCredential(String name, Uri url, String token) async {
    // If the app dies in between, the token must not belong to the old address.
    _kernel.storage.write(_originKeyOf(name), null);
    await _kernel.host.secrets.write(_secretOf(name), token);
    _kernel.storage.write(_originKeyOf(name), originOfServer(url));
  }

  // Addresses. One with a key in it is in the keychain, and the configuration
  // has stars where the key is.

  /// The keychain entry with all of the address of the server [name].
  static String addressSecretOf(String name) => 'mcp_address_$name';

  /// Where requests to [server] go. If its address was changed behind our back,
  /// that is the new one, and the key goes nowhere.
  Future<Uri> addressOf(McpServer server) async {
    final shown = server.url!;
    if (!hasStars(shown)) return shown;
    final whole = await _wholeAddressOf(server.name);
    return whole == null || behindStars(shown, whole) == null
        ? shown
        : Uri.parse(whole);
  }

  /// Keeps [url] for the server [name], which was [before] until now. Gives what
  /// the configuration gets. Stars in [url] are what somebody was shown, and mean
  /// what they meant there.
  Future<Uri> storeAddress(String name, Uri url, McpServer? before) async {
    final known = hasStars(url) ? await _wholeAddressOf(name) : null;
    final whole = switch (before?.url) {
      final shown? when known != null => withoutStars(
        url,
        shown: shown,
        whole: known,
      ),
      _ => url,
    };
    final shown = shownAddress(whole);
    if (shown == whole) {
      await _kernel.host.secrets.delete(addressSecretOf(name));
    } else {
      await _kernel.host.secrets.write(addressSecretOf(name), '$whole');
    }
    return shown;
  }

  Future<String?> _wholeAddressOf(String name) =>
      _kernel.host.secrets.read(addressSecretOf(name));

  // Headers. Their names are not in the configuration either, because only
  // together with their values do they mean anything.

  Set<String> _headersOf(String name, Uri url) {
    final json = tryDecodeJsonObject(
      _kernel.storage.read(headersKeyOf(name)) ?? '',
    );
    return json?.str('origin') == originOfServer(url)
        ? json!.strings('names').toSet()
        : const {};
  }

  /// The headers the owner gave for [server], with names in lower case.
  Future<Map<String, String>> headersFor(McpServer server) async {
    if (server.url == null || server.headers.isEmpty) return const {};
    final json = tryDecodeJsonObject(
      await _kernel.host.secrets.read(headersSecretOf(server.name)) ?? '',
    );
    return {
      for (final MapEntry(:key, :value) in (json ?? const {}).entries)
        if (value is String) key.toLowerCase(): value,
    };
  }

  /// Keeps [headers] for the server [name] at [url]. Without any, those that are
  /// there are deleted.
  Future<void> storeHeaders(
    String name,
    Uri? url,
    Map<String, String> headers,
  ) async {
    // As with the token, they must not belong to the old address in between.
    _kernel.storage.write(headersKeyOf(name), null);
    if (headers.isEmpty || url == null) {
      return _kernel.host.secrets.delete(headersSecretOf(name));
    }
    await _kernel.host.secrets.write(
      headersSecretOf(name),
      jsonEncode(headers),
    );
    _kernel.storage.write(headersKeyOf(name), headersNote(url, headers.keys));
  }

  static String headersSecretOf(String name) => 'mcp_headers_$name';

  static String headersKeyOf(String name) => 'mcp.headers.$name';

  /// What is stored next to the headers [names] for [url].
  static String headersNote(Uri url, Iterable<String> names) =>
      jsonEncode({'origin': originOfServer(url), 'names': names.toList()});

  // Programs

  /// Whether the owner has allowed the program as it is configured now.
  bool isAllowed(McpServer server) =>
      _kernel.storage.read(_originKeyOf(server.name)) == identityOf(server);

  /// Writes the program of [server] into the configuration and allows it.
  /// Variables without one of [values] keep what they had, if it is the same
  /// program.
  Future<void> storeProgram(
    McpServer server,
    Map<String, String> values,
  ) async {
    final name = server.name;
    final program = server.program!;
    final before = _entryOf(name) ?? const <String, Object?>{};
    final oldNames = before.object('env') ?? const {};
    final old = _read(name, before);
    final isSame = old != null && originOf(old) == originOf(server);
    final all =
        {
          if (isSame) ...{
            // What somebody wrote into the configuration by hand.
            for (final MapEntry(:key, :value) in oldNames.entries)
              if (!_reference.hasMatch('$value')) key: '$value',
            ...?await _valuesOf(name, before),
          },
          ...values,
        }..removeWhere(
          (name, value) => value.isEmpty || !program.variables.contains(name),
        );
    _kernel.storage.write(_originKeyOf(name), null);
    await _kernel.config.patch(byOwner: true, {
      'mcp_servers': {
        name: {
          'url': null,
          'command': program.command,
          'args': program.arguments,
          'env': {
            for (final old in oldNames.keys)
              if (!program.variables.contains(old)) old: null,
            for (final variable in program.variables)
              variable: all.containsKey(variable) ? '\${$variable}' : '',
          },
          'workspace': program.workspaceOf,
          'title': server.title,
          'enabled': server.isEnabled,
          'agents': server.agentIds?.toList(),
        },
      },
    });
    final identity = identityOf(server);
    await _kernel.host.secrets.write(
      programSecretOf(name),
      jsonEncode({'program': identity, 'values': all}),
    );
    await _kernel.host.secrets.delete(_secretOf(name));
    await _kernel.host.secrets.delete(addressSecretOf(name));
    await storeHeaders(name, null, const {});
    _kernel.storage.write(_originKeyOf(name), identity);
  }

  /// The environment of the program [server], or null when the owner has not
  /// allowed it on this phone.
  Future<Map<String, String>?> environmentOf(McpServer server) async {
    final entry = _entryOf(server.name);
    if (entry == null || !isAllowed(server)) return null;
    final values = await _valuesOf(server.name, entry);
    if (values == null) {
      // The keychain did not come along to this phone, so ask again.
      _kernel.storage.write(_originKeyOf(server.name), null);
    }
    return values;
  }

  /// The values for the variables of [entry]: those in the keychain, and what
  /// somebody wrote into the configuration by hand. Null without consent for
  /// exactly this program.
  Future<Map<String, String>?> _valuesOf(String name, JsonMap entry) async {
    final stored = tryDecodeJsonObject(
      await _kernel.host.secrets.read(programSecretOf(name)) ?? '',
    );
    if (stored == null || stored.str('program') != _programIdentity(entry)) {
      return null;
    }
    final secrets = stored.object('values') ?? const {};
    final values = <String, String>{};
    for (final MapEntry(:key, :value)
        in (entry.object('env') ?? const {}).entries) {
      if (!isVariableName(key)) continue;
      var isKnown = true;
      final text = '$value'.replaceAllMapped(_reference, (match) {
        final secret = secrets[match[1]!];
        if (secret == null) isKnown = false;
        return '${secret ?? ''}';
      });
      if (isKnown && text.isNotEmpty) values[key] = text;
    }
    return values;
  }

  static final RegExp _reference = RegExp(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}');
}

const String _waiting = 'waiting:';
const String _programSecret = 'mcp_program_';

String _programIdentity(JsonMap entry) {
  final parts = canonicalJson([for (final key in programKeys) entry[key]]);
  return 'program:${sha256.convert(utf8.encode(parts))}';
}

/// What to store for a program that was brought over and that the owner still
/// has to allow: the start of the name of its keychain entry and its value with
/// [values], and what `mcp.origin` of the server says.
({String key, String value, String origin}) waitingProgram(
  JsonMap entry,
  Map<String, String> values,
) {
  final identity = _programIdentity(entry);
  return (
    key: _programSecret,
    value: jsonEncode({'program': identity, 'values': values}),
    origin: '$_waiting$identity',
  );
}

/// Whether a program may get a variable with this name. Those of the loader and
/// of PRoot would change what runs the sandbox, and not only what is in it.
bool isVariableName(String name) =>
    RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,199}$').hasMatch(name) &&
    !name.startsWith(RegExp('LD_|PROOT_'));

String originOfServer(Uri url) => '${url.scheme}://${url.host}:${url.port}';

/// Whether the spelling of the address says it is a server at home, where
/// certificates are rare.
bool isNearbyServer(Uri url) =>
    refusalOfUrl(url) != null || isLocalLiteral(url);
