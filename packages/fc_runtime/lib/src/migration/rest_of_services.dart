import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../mcp/mcp_settings.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_of_tools.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The MCP servers that 2.0.0 left out or turned off: it ran no programs, had no
/// headers, and neither used an address without encryption nor one with a key in
/// it.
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
        // One that is somewhere else by now is the user's.
        if (there != null && _isSamePlace(there['url'], service['url'])) {
          await _repair(name, service, there);
        }
      } else if (there == null) {
        programs.add(name);
        _add(name, service);
      }
    }
    RestOfTools(_trial, _home, _plan).ofServices(programs);
  }

  /// 2.0.0 left out what comes after the question mark, if a key was in it.
  static bool _isSamePlace(Object? there, Object? now) {
    (String, String, int, String)? place(Object? address) =>
        switch (Uri.tryParse('$address')) {
          final url? => (url.scheme, url.host, url.port, url.path),
          null => null,
        };
    return place(there) == place(now);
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
    final isOff = there['enabled'] == false;
    final isWanted = service['enabled'] == true;
    final isAsLeft =
        isOff &&
        (!isWanted ||
            _home.wasTold(MigrationNoticeKind.mcpServerOff, 'server', name));
    if (!isAsLeft) return _headers(name, Uri.parse('${service['url']}'));
    await _replace(name, service, there);
    if (!isWanted) return;
    _plan
      ..settle(MigrationNoticeKind.mcpServerOff, 'server', name)
      ..addedServers += 1;
    final told = {for (final notice in _home.first.notices) '$notice'};
    for (final notice in _trial.journal.notices) {
      final MigrationNotice(:values) = notice;
      final isAboutIt =
          values['server'] == name ||
          values['kind'] == 'mcp' && values['name'] == name;
      if (isAboutIt && !told.contains('$notice')) _plan.notices.add(notice);
    }
  }

  /// Puts everything that belongs to the server [name] now in the place of what
  /// 2.0.0 made of it, wherever that is.
  Future<void> _replace(String name, JsonMap service, JsonMap there) async {
    _plan.changeConfig([_section, name], was: there, now: service);
    final secret = RegExp('^mcp_[a-z]+_$name\$');
    for (final key in _trial.secrets.collected.keys.where(secret.hasMatch)) {
      // One that is there is the same, or the user has typed it since.
      if (await _readSecret(key) == null) _plan.takeSecret(_trial, key);
    }
    final note = RegExp('^app\\.mcp\\.[a-z]+\\.$name\$');
    const notes = 'app.mcp.';
    final now = _trial.home.meta.readAll(notes);
    for (final key in {..._home.meta.readAll(notes).keys, ...now.keys}) {
      if (note.hasMatch(key)) _plan.meta[key] = now[key];
    }
  }

  static const String _token = 'authorization';

  Future<void> _headers(String name, Uri url) async {
    final headers = tryDecodeJsonObject(
      _trial.secrets.collected[McpSettings.headersSecretOf(name)],
    );
    final note = 'app.${McpSettings.headersKeyOf(name)}';
    if (headers == null || _home.meta.read(note) != null) return;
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
