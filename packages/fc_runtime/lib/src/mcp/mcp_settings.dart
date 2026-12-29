import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../api/mcp_server.dart';
import '../kernel/kernel.dart';
import '../tools/net/address_guard.dart';
import '../tools/text_window.dart';
import 'mcp_address.dart';
import 'mcp_change.dart';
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
  McpSettings(this._kernel);

  final Kernel _kernel;
  late final McpAddresses addresses = McpAddresses(_kernel, this);

  /// Around everything that reads a server and then changes it. A change that
  /// is undone would take the secrets of another one with it.
  final Mutex lock = Mutex();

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

  /// What the credential of [name] belongs to. While it changes, that is two.
  Set<String> _originsOf(String name) => {
    ...?_kernel.storage.read(_originKeyOf(name))?.split('\n'),
  };

  bool hasCredential(McpServer server) => switch (server.url) {
    final url? => _originsOf(server.name).contains(originOfServer(url)),
    null =>
      server.program!.variables.isNotEmpty &&
          (isAllowed(server) ||
              _originsOf(server.name)
                  .contains('$_waiting${identityOf(server)}')),
  };

  Future<String?> _tokenFor(McpServer server) async {
    if (!hasCredential(server)) return null;
    final entry = await _kernel.host.secrets.read(_secretOf(server.name));
    // It may be the one of another server by now. The note changes first.
    return hasCredential(server) ? heldFor(entry, originOf(server)) : null;
  }

  /// The headers with secrets for a request to [server].
  Future<Map<String, String>> credentialsFor(McpServer server) async {
    final token = await _tokenFor(server);
    return {
      ...await headersFor(server),
      if (token != null) 'authorization': 'Bearer $token',
    };
  }

  Future<void> forget(String name) async {
    await _kernel.host.secrets.delete(addressSecretOf(name));
    await _forgetHeaders(name);
    _kernel.storage.write(_originKeyOf(name), null);
    await _kernel.host.secrets.delete(_secretOf(name));
    await _kernel.host.secrets.delete(programSecretOf(name));
  }

  /// What changes in the keychain when [server] takes the place of [before],
  /// and the address that the configuration gets.
  ///
  /// Without a [token] it keeps the one it has if [keepsToken] says so. Null for
  /// [headers] keeps those it has.
  Future<({McpChange change, Uri shown})> changeTo(
    McpServer server,
    McpServer? before, {
    required String? token,
    required bool keepsToken,
    required Map<String, String>? headers,
  }) async {
    final name = server.name;
    final url = server.url!;
    final origin = originOfServer(url);
    final change = McpChange(_kernel);
    final shown = await addresses.change(change, name, url, before);
    final old = before?.url == null ? null : before;
    if (token != null && token.isNotEmpty) {
      final known = old == null ? null : await _tokenFor(old);
      change.replace(
        _secretOf(name),
        next: (about: origin, value: token),
        before: known == null ? null : (about: originOf(old!), value: known),
        settled: token,
        noteKey: _originKeyOf(name),
        note: origin,
      );
    } else if (!keepsToken) {
      change.delete(_secretOf(name), noteKey: _originKeyOf(name));
    }
    if (before?.program != null) change.delete(programSecretOf(name));
    if (headers != null && headers.isNotEmpty) {
      final known = old == null
          ? const <String, String>{}
          : await headersFor(old);
      change.replace(
        headersSecretOf(name),
        next: (about: origin, value: jsonEncode(headers)),
        before: known.isEmpty
            ? null
            : (about: originOf(old!), value: jsonEncode(known)),
        settled: jsonEncode(headers),
        noteKey: headersKeyOf(name),
        note: headersNote(url, headers.keys),
      );
    } else if (headers != null) {
      change.delete(headersSecretOf(name), noteKey: headersKeyOf(name));
    }
    return (change: change, shown: shown);
  }

  /// The keychain entry with all of the address of the server [name].
  static String addressSecretOf(String name) => 'mcp_address_$name';

  // Headers. Their names are not in the configuration either, because only
  // together with their values do they mean anything.

  Set<String> _headersOf(String name, Uri url) {
    final notes = _kernel.storage.read(headersKeyOf(name)) ?? '';
    for (final note in notes.split('\n')) {
      final json = tryDecodeJsonObject(note);
      if (json?.str('origin') == originOfServer(url)) {
        return json!.strings('names').toSet();
      }
    }
    return const {};
  }

  /// The headers the owner gave for [server], with names in lower case.
  Future<Map<String, String>> headersFor(McpServer server) async {
    final McpServer(:name, :url) = server;
    // Not `server.headers`: a connection may know the server as it was.
    if (url == null || _headersOf(name, url).isEmpty) return const {};
    final entry = await _kernel.host.secrets.read(headersSecretOf(name));
    if (_headersOf(name, url).isEmpty) return const {};
    final json = tryDecodeJsonObject(heldFor(entry, originOf(server)) ?? '');
    return {
      for (final MapEntry(:key, :value) in (json ?? const {}).entries)
        if (value is String) key.toLowerCase(): value,
    };
  }

  Future<void> _forgetHeaders(String name) {
    _kernel.storage.write(headersKeyOf(name), null);
    return _kernel.host.secrets.delete(headersSecretOf(name));
  }

  static String headersSecretOf(String name) => 'mcp_headers_$name';

  static String headersKeyOf(String name) => 'mcp.headers.$name';

  /// What is stored next to the headers [names] for [url].
  static String headersNote(Uri url, Iterable<String> names) =>
      jsonEncode({'origin': originOfServer(url), 'names': names.toList()});

  // Programs

  /// Whether the owner has allowed the program as it is configured now.
  bool isAllowed(McpServer server) =>
      _originsOf(server.name).contains(identityOf(server));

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
    await _forgetHeaders(name);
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
