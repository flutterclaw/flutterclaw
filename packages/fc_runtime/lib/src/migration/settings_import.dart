import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../mcp/mcp_names.dart';
import '../mcp/mcp_server_check.dart';
import '../mcp/mcp_settings.dart';
import '../mcp/mcp_words.dart';
import '../services/models/provider_settings.dart';
import '../services/shared/names.dart';
import '../tools/web/web_search_tool.dart';
import 'legacy_config.dart';
import 'legacy_tools.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';

/// The sections of the settings that are not about agents, models or channels.
final class SettingsImport {
  SettingsImport(this._config, this._secrets, this._journal, this._home);

  /// Keychain entry with the token clients of version 1 connected with.
  static const String gatewayTokenName = 'gateway_version1_token';

  final LegacyConfig _config;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;
  final NewHome _home;

  final JsonMap settings = {};
  int mcpServers = 0;

  /// What the tools of a server began with in version 1, and its name now.
  final List<({String prefix, String server})> _toolPrefixes = [];

  Future<void> run() async {
    await _journal.guard('config.json', _gateway);
    await _journal.guard('config.json', _servers);
    await _journal.guard('config.json', _tools);
    await _journal.guard('config.json', _compression);
    await _journal.guard('config.json', _calls);
  }

  /// The voice of calls. Version 1 always wrote one down, so only a name that is
  /// not the usual one was chosen, and it offered one that no model has.
  Future<void> _calls() async {
    final voice = _config.json
        .object('agents')
        ?.object('defaults')
        ?.text('live_voice_name');
    if (voice == null || const {'Puck', 'Shimmer'}.contains(voice)) return;
    if (!RegExp(r'^[A-Z][a-z]{2,20}$').hasMatch(voice)) return;
    settings['voice_call'] = {'voice': voice};
  }

  Future<void> _gateway() async {
    final gateway = _config.section('gateway');
    final host = gateway.text('host') ?? '127.0.0.1';
    final port = gateway.integer('port');
    settings['gateway'] = {
      'enabled': gateway.boolean('auto_start') ?? true,
      if (port != null && port >= 1024 && port <= 65535 && port != 9120)
        'openclaw_port': port,
    };
    // Version 1 also ran in the background if it was to start by itself.
    if (gateway.boolean('auto_start') case final startsAlone?) {
      settings['energy'] = {'mode': startsAlone ? 'always' : 'open'};
    }
    if (!const {'127.0.0.1', 'localhost', '::1'}.contains(host)) {
      _journal.note(MigrationNoticeKind.gatewayNowLocal);
    }
    final token = await _secrets.resolve(
      gateway.text('token'),
      kind: 'gateway',
      name: 'gateway',
    );
    if (token != null) _secrets.keep(gatewayTokenName, token);
  }

  Future<void> _servers() async {
    final servers = <String, Object?>{};
    for (final server in _config.json.objects('mcp_servers')) {
      if (server.str('transport_type') == 'stdio') {
        _program(server, servers);
        continue;
      }
      final url = _addressOf(server);
      final given = server.text('name') ?? url?.host ?? 'server';
      if (url == null) {
        _journal.note(MigrationNoticeKind.mcpServerOff, {
          'server': given,
          'reason': 'address',
        });
        continue;
      }
      final name = _nameOf(given, servers);
      final headers = server.object('headers') ?? const {};
      final token = await _tokenOf(server, headers, name);
      final others = {
        for (final MapEntry(:key, :value) in headers.entries)
          if (key.toLowerCase() != 'authorization') key.toLowerCase(): '$value',
      };
      final canSend = others.entries.every(
        (header) => isHeader(header.key, header.value),
      );
      final isSafe =
          url.isScheme('https') || ProviderSettings.isHomeAddress(url);
      final isClean = !SecretTransfer.isIn('$url');
      final wasOn = server.boolean('enabled') ?? true;
      final isOn = wasOn && isSafe && isClean && canSend;
      servers[name] = {
        'url': '${isClean ? url : url.replace(query: '')}'.replaceFirst(
          RegExp(r'\?$'),
          '',
        ),
        'enabled': isOn,
      };
      if (isOn) mcpServers++;
      if (token != null) {
        _secrets.keep('mcp_token_$name', token);
        // Ties the token to the server, as the runtime does.
        _home.meta.write('app.mcp.origin.$name', originOfServer(url));
      }
      if (others.isNotEmpty && canSend) {
        _secrets.keep(McpSettings.headersSecretOf(name), jsonEncode(others));
        _home.meta.write(
          'app.${McpSettings.headersKeyOf(name)}',
          McpSettings.headersNote(url, others.keys),
        );
      }
      if (wasOn && !isOn) {
        _journal.note(MigrationNoticeKind.mcpServerOff, {
          'server': name,
          'reason': isSafe && isClean ? 'headers' : 'address',
        });
      }
    }
    if (servers.isNotEmpty) settings['mcp_servers'] = servers;
  }

  String _nameOf(String given, Map<String, Object?> taken) {
    final name = uniqueId(
      idFromName(given, fallback: 'server'),
      taken.containsKey,
    );
    _toolPrefixes.add((
      prefix:
          'mcp_${given.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '_')}_',
      server: name,
    ));
    return name;
  }

  /// A server that is a program. Version 1 could not run one, and let agents add
  /// them as well, so the user has not agreed to it yet: it waits for that.
  void _program(JsonMap server, Map<String, Object?> servers) {
    final command = server.text('command');
    // One without a command never was anything.
    if (command == null) return;
    final given = server.text('name') ?? command.split('/').last;
    final name = _nameOf(given, servers);
    final (:arguments, :values) = withoutSecrets(
      [for (final argument in server.list('args')) '$argument'],
      {
        for (final MapEntry(:key, :value)
            in (server.object('env') ?? const {}).entries)
          if (isVariableName(key)) key: '$value',
      },
    );
    final isOn = server.boolean('enabled') ?? true;
    final program = {
      'command': command,
      'args': arguments,
      'env': {
        for (final MapEntry(:key, :value) in values.entries)
          key: value.isEmpty ? '' : '\${$key}',
      },
    };
    servers[name] = {...program, 'enabled': isOn};
    final (:key, :value, :origin) = waitingProgram(program, values);
    _secrets.keep('$key$name', value);
    _home.meta.write('app.mcp.origin.$name', origin);
    if (!isOn) return;
    mcpServers++;
    _journal.note(MigrationNoticeKind.mcpServerAsks, {'server': name});
  }

  static Uri? _addressOf(JsonMap server) {
    final url = Uri.tryParse(
      server.text('base_url') ?? server.text('url') ?? '',
    );
    final isUsable =
        url != null &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty &&
        (url.isScheme('https') || url.isScheme('http')) &&
        RegExp(r'^https?://[^\s@]+$').hasMatch('$url');
    return isUsable ? url.removeFragment() : null;
  }

  Future<String?> _tokenOf(JsonMap server, JsonMap headers, String name) {
    final header = headers.entries
        .where((entry) => entry.key.toLowerCase() == 'authorization')
        .map((entry) => entry.value)
        .whereType<String>()
        .firstOrNull;
    return _secrets.resolve(
      server.text('bearer_token') ??
          header?.replaceFirst(
            RegExp(r'^\s*bearer\s+', caseSensitive: false),
            '',
          ),
      kind: 'mcp',
      name: name,
    );
  }

  Future<void> _tools() async {
    final tools = _config.section('tools');
    final rules = <String, String>{};
    for (final name in tools.strings('disabled')) {
      final successors = name.startsWith('mcp_')
          ? _ofServers(name)
          : successorsOf(name);
      for (final tool in successors) {
        rules[tool] = 'deny';
      }
      if (successors.isEmpty) {
        _journal.note(MigrationNoticeKind.toolRuleDropped, {'tool': name});
      }
    }
    final web = tools.object('web');
    if (web != null) await _search(web, rules);
    if (rules.isNotEmpty) settings['approvals'] = {'tools': rules};
  }

  /// Names of the tools of MCP servers contain that of the server, which can be
  /// another one now.
  List<String> _ofServers(String tool) => [
    for (final (:prefix, :server) in _toolPrefixes)
      if (tool.startsWith(prefix) && tool.length > prefix.length)
        if (tool.substring(prefix.length) case final own)
          nameMcpTools({
            server: [own],
          })[server]![own]!,
  ];

  /// Version 1 asked the first service that was turned on and had a key.
  Future<void> _search(JsonMap web, Map<String, String> rules) async {
    final keys = <String>[];
    for (final (service, secret) in const [
      ('brave', WebSecrets.brave),
      ('tavily', WebSecrets.tavily),
    ]) {
      final section = web.object(service);
      final key = await _secrets.resolve(
        section?.text('api_key'),
        kind: 'search',
        name: service,
      );
      if (key == null) continue;
      _secrets.keep(secret, key);
      if (section!.flag('enabled')) keys.add(service);
    }
    final perplexity = web.object('perplexity');
    final hadPerplexity =
        (perplexity?.flag('enabled') ?? false) &&
        perplexity?.text('api_key') != null;
    if (hadPerplexity) {
      _journal.note(MigrationNoticeKind.searchServiceUnsupported, {
        'service': 'perplexity',
      });
    }
    final hasFree = web.object('duckduckgo')?.boolean('enabled') ?? true;
    if (keys.isEmpty && !hasFree) {
      // With every service turned off, version 1 did not search at all.
      rules['web_search'] = 'deny';
      return;
    }
    settings['web'] = {'search_backend': keys.firstOrNull ?? 'duckduckgo'};
  }

  void _compression() {
    final defaults =
        _config.section('agents').object('defaults') ??
        const <String, Object?>{};
    final threshold = defaults.number('auto_compact_threshold');
    // The value every new installation had is not a choice of the user.
    final isChosen = threshold != null && threshold != 0.85;
    final values = withoutNulls({
      'enabled': defaults.boolean('auto_compact_enabled') == false
          ? false
          : null,
      'threshold': isChosen && threshold.isFinite
          ? threshold.clamp(0.1, 0.95).toDouble()
          : null,
    });
    if (values.isNotEmpty) settings['compression'] = values;
  }
}
