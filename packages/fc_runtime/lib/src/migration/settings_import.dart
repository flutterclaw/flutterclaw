import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart' hide MailSettings;

import '../api/mail.dart';
import '../mcp/mcp_names.dart';
import '../mcp/mcp_server_check.dart';
import '../mcp/mcp_settings.dart';
import '../mcp/mcp_words.dart';
import '../services/mail/mail_settings.dart';
import '../services/shared/names.dart';
import '../services/skills/skill_hub_account.dart';
import '../tools/net/host_kind.dart';
import '../tools/net/shown_address.dart';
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

  /// The servers of version 1, by the name that each has now.
  final Map<String, JsonMap> oldServers = {};

  /// What the tools of a server began with in version 1, and its name now.
  final List<({String prefix, String server})> _toolPrefixes = [];

  Future<void> run() async {
    await _journal.guard('config.json', _gateway);
    await _journal.guard('config.json', _servers);
    await _journal.guard('config.json', _mail);
    await _journal.guard('config.json', _tools);
    await _journal.guard('config.json', _compression);
    await _journal.guard('config.json', _calls);
    if (await _secrets.read('api_key_clawhub') case final token?) {
      _secrets.keep(SkillHubAccount.secretName, token);
    }
  }

  /// The model and the voice of calls. Version 1 always wrote a voice down, so
  /// only a name that is not the usual one was chosen, and it offered one that no
  /// model has.
  Future<void> _calls() async {
    final old = _config.json.object('agents')?.object('defaults');
    final voice = old?.text('live_voice_name');
    final hasVoice =
        voice != null &&
        !const {'Puck', 'Shimmer'}.contains(voice) &&
        RegExp(r'^[A-Z][a-z]{2,20}$').hasMatch(voice);
    // The models version 1 offered. It wrote one down only when it was chosen.
    final model = switch (old?.text('live_voice_model_id')?.split('/').last) {
      final id? when id == 'gemini-3.1-flash-live-preview' => id,
      // Google renamed it.
      'gemini-2.5-flash-preview-native-audio-dialog' =>
        'gemini-2.5-flash-native-audio-preview-12-2025',
      _ => null,
    };
    if (!hasVoice && model == null) return;
    settings['voice_call'] = {'model': ?model, if (hasVoice) 'voice': voice};
  }

  /// Version 1 made long keys. A shorter one was chosen by the user, and somebody
  /// in the same network might guess it.
  static const int _shortestToken = 16;

  Future<void> _gateway() async {
    final gateway = _config.section('gateway');
    final host = gateway.text('host') ?? '127.0.0.1';
    final port = gateway.integer('port');
    settings['gateway'] = {
      'enabled': gateway.boolean('auto_start') ?? true,
      if (port != null && port >= 1024 && port <= 65535 && port != 9120)
        'openclaw_port': port,
      // The web address for tasks, which was on unless somebody wrote this.
      if (gateway.boolean('webhook_enabled') == false) 'peer_api': false,
    };
    // Version 1 also ran in the background if it was to start by itself.
    if (gateway.boolean('auto_start') case final startsAlone?) {
      settings['energy'] = {'mode': startsAlone ? 'always' : 'open'};
    }
    final token = await _secrets.resolve(
      gateway.text('token'),
      kind: 'gateway',
      name: 'gateway',
    );
    // Without a token version 1 did not open to the network either.
    if (token == null) return;
    _secrets.keep(gatewayTokenName, token);
    if (token.length < _shortestToken) {
      _journal.note(MigrationNoticeKind.gatewayKeyIsShort);
    }
    if (!const {'127.0.0.1', 'localhost', '::1'}.contains(host)) {
      settings['gateway'] = {...?settings.object('gateway'), 'lan': true};
      _journal.note(MigrationNoticeKind.gatewayStaysOpen);
    }
  }

  Future<void> _servers() async {
    final servers = <String, Object?>{};
    for (final server in _config.json.objects('mcp_servers')) {
      if (server.str('transport_type') == 'stdio') {
        _program(server, servers);
        continue;
      }
      final address = _addressOf(server);
      final given = server.text('name') ?? address?.host ?? 'server';
      if (address == null) {
        _journal.note(MigrationNoticeKind.mcpServerOff, {
          'server': given,
          'reason': 'noAddress',
        });
        continue;
      }
      final name = _nameOf(server, given);
      final url = address.replace(userInfo: '');
      final shown = shownAddress(url);
      final headers = server.object('headers') ?? const {};
      final token = await _tokenOf(server, headers, name);
      final others = {
        // What the requests of version 1 made of it.
        if (address.userInfo.isNotEmpty)
          'authorization':
              'Basic ${base64Encode(utf8.encode(address.userInfo))}',
        for (final MapEntry(:key, :value) in headers.entries)
          if (_bearerIn(key, value) == null && !isOwnHeader(key))
            key.toLowerCase(): '$value',
      };
      final canSend = others.entries.every(
        (header) => isHeader(header.key, header.value),
      );
      final wasOn = server.boolean('enabled') ?? true;
      final isOn = wasOn && canSend;
      servers[name] = {'url': '$shown', 'enabled': isOn};
      if (isOn) mcpServers++;
      if (shown != url) {
        _secrets.keep(McpSettings.addressSecretOf(name), '$url');
      }
      if (token != null) {
        _secrets.keep('mcp_token_$name', token);
        // Ties it to the server, as the runtime does.
        _home.meta.write('app.mcp.origin.$name', originOfServer(url));
      }
      if (others.isNotEmpty && canSend) {
        _secrets.keep(McpSettings.headersSecretOf(name), jsonEncode(others));
        _home.meta.write(
          'app.${McpSettings.headersKeyOf(name)}',
          McpSettings.headersNote(url, others.keys),
        );
      }
      if (isOn && url.isScheme('http') && !isAtHome(url)) {
        _journal.note(MigrationNoticeKind.addressNotEncrypted, {
          'kind': 'mcp',
          'name': name,
        });
      }
      if (wasOn && !isOn) {
        _journal.note(MigrationNoticeKind.mcpServerOff, {
          'server': name,
          'reason': 'headers',
        });
      }
    }
    if (servers.isNotEmpty) settings['mcp_servers'] = servers;
  }

  String _nameOf(JsonMap server, String given) {
    final name = uniqueId(
      idFromName(given, fallback: 'server'),
      oldServers.containsKey,
    );
    oldServers[name] = server;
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
    final name = _nameOf(server, given);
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

  /// The email accounts, which version 1 had no page for: whoever has one wrote
  /// it into the file.
  Future<void> _mail() async {
    final accounts = <String, Object?>{};
    for (final old in _config.json.objects('email_accounts')) {
      final address = (old.text('email') ?? '').trim();
      final imap = _mailServer(old, 'imap', 993);
      final smtp = _mailServer(old, 'smtp', 587);
      final isUsable =
          MailAddress.isUsable(address) && imap != null && smtp != null;
      if (!isUsable) {
        _journal.note(MigrationNoticeKind.mailAccountUnusable, {
          'account': address.isEmpty ? old.text('label') ?? '' : address,
        });
        continue;
      }
      final id = uniqueId(
        idFromName(address, fallback: 'mail'),
        accounts.containsKey,
      );
      final account = MailAccount(
        id: id,
        address: address,
        imap: imap,
        smtp: smtp,
      );
      accounts[id] = withoutNulls(MailSettings.entryOf(account));
      final oldId = old.text('id');
      final password = oldId == null
          ? null
          : await _secrets.read('secret_email_$oldId');
      if (password == null) {
        _journal.note(MigrationNoticeKind.secretMissing, {
          'kind': 'email',
          'name': address,
        });
        continue;
      }
      _secrets.keep(MailSettings.secretOf(id), password);
      _home.meta.write(
        MailSettings.storedBondKeyOf(id),
        MailSettings.bondOf(account),
      );
    }
    if (accounts.isNotEmpty) settings[MailSettings.section] = accounts;
  }

  /// Version 1 could also be told to sign in without encryption. That is not
  /// taken over: the usual way for the port is used.
  static MailServer? _mailServer(JsonMap old, String kind, int usualPort) {
    final host = old.text('${kind}_host')?.trim() ?? '';
    final port = old.integer('${kind}_port') ?? usualPort;
    return isMailHost(host) && port >= 1 && port <= 65535
        ? MailServer.at(host, port)
        : null;
  }

  static Uri? _addressOf(JsonMap server) {
    final url = Uri.tryParse(
      server.text('base_url') ?? server.text('url') ?? '',
    );
    final isUsable =
        url != null &&
        url.host.isNotEmpty &&
        (url.isScheme('https') || url.isScheme('http'));
    return isUsable ? url.removeFragment() : null;
  }

  /// The token in a header, if that is what it is there for.
  static String? _bearerIn(String header, Object? value) =>
      header.toLowerCase() == 'authorization' && value is String
      ? RegExp(
          r'^\s*bearer\s+(\S.*)$',
          caseSensitive: false,
        ).firstMatch(value)?.group(1)
      : null;

  Future<String?> _tokenOf(JsonMap server, JsonMap headers, String name) {
    final header = headers.entries
        .map((entry) => _bearerIn(entry.key, entry.value))
        .nonNulls
        .firstOrNull;
    return _secrets.resolve(
      server.text('bearer_token') ?? header,
      kind: 'mcp',
      name: name,
    );
  }

  Future<void> _tools() async {
    final tools = _config.section('tools');
    final rules = <String, String>{};
    for (final name in tools.strings('disabled')) {
      final successors = switch (successorsOf(name)) {
        [] => rulesOfServers(name),
        final known => known,
      };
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
  /// another one now. With [only], those of these servers.
  List<String> rulesOfServers(String tool, {Set<String>? only}) => [
    for (final (:prefix, :server) in _toolPrefixes)
      if ((only?.contains(server) ?? true) &&
          tool.startsWith(prefix) &&
          tool.length > prefix.length)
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
    if (defaults.boolean('memory_flush_enabled') == false) {
      settings['memory'] = {'flush_min_turns': 0};
    }
  }
}
