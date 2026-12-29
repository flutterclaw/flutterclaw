import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../mcp/mcp_settings.dart';
import '../services/models/provider_settings.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_of_tools.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The MCP servers that 2.0.0 left out or had to turn off: it ran no programs,
/// had no headers, and sent nothing without encryption, not even when there was
/// nothing to hide.
final class RestOfServices {
  RestOfServices(this._trial, this._home, this._plan, this._readSecret);

  static const String _section = 'mcp_servers';

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Reads the keychain of this version.
  final Future<String?> Function(String name) _readSecret;

  Future<void> run() async {
    final programs = <String>{};
    final all = _trial.settings.settings.object(_section) ?? const {};
    for (final MapEntry(key: name, :value) in all.entries) {
      final service = asJsonMap(value)!;
      final there = asJsonMap(_home.valueAt([_section, name]));
      if (service['command'] == null) {
        // One with another address is the user's.
        if (there != null && there['url'] == service['url']) {
          await _repair(name, service, there);
        }
      } else if (there == null) {
        programs.add(name);
        _add(name, service);
      }
    }
    RestOfTools(_trial, _home, _plan).ofServices(programs);
  }

  /// Adds a program, which waits for the consent of the user.
  void _add(String name, JsonMap service) {
    _plan
      ..changeConfig([_section, name], now: service)
      ..takeSecret(_trial, McpSettings.programSecretOf(name))
      ..takeMeta(_trial, 'app.mcp.origin.$name')
      ..addNotices(
        _trial,
        MigrationNoticeKind.mcpServerAsks,
        about: {'server': name},
      );
    if (service['enabled'] == true) _plan.addedServers++;
  }

  Future<void> _repair(String name, JsonMap service, JsonMap there) async {
    final url = Uri.parse('${service['url']}');
    final headers = tryDecodeJsonObject(
      _trial.secrets.collected[McpSettings.headersSecretOf(name)],
    );
    if (headers != null) await _headers(name, url, headers);
    final wasTurnedOff =
        (headers ?? const {}).keys.any((header) => header != _token) ||
        url.isScheme('http') && !ProviderSettings.isHomeAddress(url);
    if (wasTurnedOff &&
        service['enabled'] == true &&
        there['enabled'] == false) {
      _plan
        ..changeConfig([_section, name, 'enabled'], was: false, now: true)
        ..settle(MigrationNoticeKind.mcpServerOff, 'server', name)
        ..addedServers += 1;
    }
  }

  static const String _token = 'authorization';

  Future<void> _headers(String name, Uri url, JsonMap headers) async {
    final note = 'app.${McpSettings.headersKeyOf(name)}';
    if (_home.meta.read(note) != null) return;
    // 2.0.0 took whatever this one had for a token, and sent it as one.
    final token = headers[_token];
    final isTaken =
        token != null &&
        await _readSecret('mcp_token_$name') == '$token'.trim();
    if (isTaken) _plan.meta['app.mcp.origin.$name'] = null;
    final kept = {
      for (final MapEntry(:key, :value) in headers.entries)
        if (key != _token || isTaken) key: value,
    };
    if (kept.isEmpty) return;
    _plan.secrets[McpSettings.headersSecretOf(name)] = jsonEncode(kept);
    _plan.meta[note] = McpSettings.headersNote(url, kept.keys);
  }
}
