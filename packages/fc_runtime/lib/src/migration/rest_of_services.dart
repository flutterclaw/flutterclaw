import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../mcp/mcp_address.dart';
import '../mcp/mcp_moved_routines.dart';
import '../mcp/mcp_settings.dart';
import '../services/shared/names.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_of_tools.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The MCP servers that 2.0.0 left out or turned off: it ran no programs, refused
/// an address with an @ in it, had no headers, and used no address without
/// encryption or with a key in it.
final class RestOfServices {
  RestOfServices(this._trial, this._home, this._plan, this._readSecret);

  static const String _section = 'mcp_servers';
  static const MigrationNoticeKind _off = MigrationNoticeKind.mcpServerOff;

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Reads the keychain of this version.
  final Future<String?> Function(String name) _readSecret;

  /// What this version makes of those of version 1, and what is in the home.
  late final JsonMap _wanted =
      _trial.settings.settings.object(_section) ?? const {};
  late final JsonMap _there = asJsonMap(_home.valueAt([_section])) ?? const {};

  Future<void> run() async {
    final added = <String>{};
    for (final name in _wanted.keys) {
      if (asJsonMap(_there[name]) case final there?) {
        final address = await _addressIn(name, there);
        // One that is somewhere else by now is the user's.
        if (_isAt(name, address)) await _repair(name, there, address!);
      } else if (_isMissing(name)) {
        added.add(name);
        await _add(name);
      }
    }
    _tellAddresses();
    RestOfTools(_trial, _home, _plan).ofServices(added);
  }

  JsonMap _entryOf(String name) => asJsonMap(_wanted[name])!;

  /// All of the address of the server [name] in version 1. Null for a program.
  String? _wholeOf(String name) =>
      _trial.secrets.collected[McpSettings.addressSecretOf(name)] ??
      _entryOf(name).text('url');

  /// All of the address of the server [name] in the home. A start of this version
  /// puts the key in it into the keychain, also when the rest had to wait.
  Future<String?> _addressIn(String name, JsonMap there) async {
    final address = Uri.tryParse(there.text('url') ?? '');
    if (address == null) return null;
    final entry = await _readSecret(McpSettings.addressSecretOf(name));
    return McpAddresses.wholeIn(entry, address) ?? '$address';
  }

  /// Whether [address] is that of the server [name]. What comes after the question
  /// mark does not count: 2.0.0 left it out if there was a key in the address.
  bool _isAt(String name, String? address) {
    String? placeOf(String? address) => switch (Uri.tryParse(address ?? '')) {
      final url? when url.host.isNotEmpty =>
        '${originOfServer(url)}${url.path}',
      _ => null,
    };
    final place = placeOf(address);
    return place != null && place == placeOf(_wholeOf(name));
  }

  /// Whether the server [name] of the home has ever told its tools.
  bool _hasAnswered(String name) =>
      _home.meta.read('app.mcp.tools.$name') != null;

  /// What version 1 called the server [name]. For one that 2.0.0 left out it said
  /// this name, and for any other one the name that it has now.
  String _givenNameOf(String name) =>
      _trial.settings.oldServers[name]!.text('name') ?? 'server';

  /// Whether 2.0.0 left the server [name] out, and the user has not made up for it.
  bool _isMissing(String name) {
    // Any other one that is not there has been removed by the user.
    if (!RestTrial.isLeftOut(_trial.settings.oldServers[name]!)) return false;
    if (_wholeOf(name) == null) return true;
    final isBack = _there.entries.any(
      (it) =>
          !_wanted.containsKey(it.key) &&
          _isAt(name, asJsonMap(it.value)?.text('url')) &&
          (_secretsOf(name).isEmpty || _hasAnswered(it.key)),
    );
    return !isBack && _home.wasTold(_off, 'server', _givenNameOf(name));
  }

  /// Adds one that was left out. A program waits for the consent of the user.
  Future<void> _add(String name) async {
    await _take(name);
    if (_wholeOf(name) != null) {
      _plan.settle(_off, 'server', _givenNameOf(name));
    }
    if (_entryOf(name)['enabled'] == true) _plan.addedServers++;
    _tell(name);
  }

  Future<void> _repair(String name, JsonMap there, String address) async {
    final isOff = there['enabled'] == false;
    final isWanted = _entryOf(name)['enabled'] == true;
    final isAsLeft =
        isOff && (!isWanted || _home.wasTold(_off, 'server', name));
    if (!isAsLeft) {
      if (!isOff) _plan.settle(_off, 'server', name);
      _hideKey(name, there, address);
      return _completeHeaders(name);
    }
    await _take(name, there: there);
    if (!isWanted) return _tellWhy(name);
    _plan
      ..settle(_off, 'server', name)
      ..addedServers += 1;
    _tell(name);
  }

  /// Takes over what there is to say about the server [name] and 2.0.0 has not
  /// said.
  void _tell(String name) {
    final told = {for (final notice in _home.first.notices) '$notice'};
    for (final notice in _trial.journal.notices) {
      final MigrationNotice(:values) = notice;
      final isAboutIt =
          values['server'] == name ||
          values['kind'] == 'mcp' && values['name'] == name;
      if (isAboutIt && !told.contains('$notice')) _plan.notices.add(notice);
    }
  }

  /// Says why the server stays off that the notices call [server], if 2.0.0 had
  /// another reason for it.
  void _tellWhy(String server) {
    bool isAboutIt(MigrationNotice notice) =>
        notice.kind == _off && notice.values['server'] == server;
    final before = _home.first.notices.where(isAboutIt).firstOrNull;
    final now = _trial.journal.notices.where(isAboutIt).firstOrNull;
    if (before == null || now == null || '$before' == '$now') return;
    _plan
      ..settle(_off, 'server', server)
      ..notices.add(now);
  }

  /// Those without an address are in no settings, unless the user has made up for
  /// it. 2.0.0 said that they had one, which is not encrypted.
  void _tellAddresses() {
    for (final MigrationNotice(:kind, :values) in _trial.journal.notices) {
      if (kind != _off || values['reason'] != 'noAddress') continue;
      final server = '${values['server']}';
      if (_there.containsKey(idFromName(server, fallback: 'server'))) {
        _plan.settle(_off, 'server', server);
      } else {
        _tellWhy(server);
      }
    }
  }

  /// The entries of the keychain that belong to the server [name].
  Iterable<String> _secretsOf(String name) => _trial.secrets.collected.keys
      .where(RegExp('^mcp_[a-z_]+_$name\$').hasMatch);

  /// Puts everything that belongs to the server [name] now in the place of what
  /// 2.0.0 made of it, wherever that is. [there] is null if that was nothing.
  Future<void> _take(String name, {JsonMap? there}) async {
    _plan.changeConfig([_section, name], was: there, now: _entryOf(name));
    for (final key in _secretsOf(name)) {
      // The address belongs to the entry. Anything else that is there is the
      // same, or the user has typed it since.
      final isTyped =
          there != null &&
          key != McpSettings.addressSecretOf(name) &&
          await _readSecret(key) != null;
      if (!isTyped) _plan.takeSecret(_trial, key);
    }
    if (await _isTokenAHeader(name)) _dropToken(name);
    final note = RegExp('^app\\.mcp\\.[a-z_]+\\.$name\$');
    // Which routines go on with it depends on what the user has done with them.
    final ofRoutines = 'app.${McpMovedRoutines.keyOf(name)}';
    for (final MapEntry(:key, :value)
        in _trial.home.meta.readAll('app.mcp.').entries) {
      if (key != ofRoutines && note.hasMatch(key)) _plan.meta[key] = value;
    }
  }

  /// Puts the key that 2.0.0 had left readable in the address of the server
  /// [name] into the keychain. An address that the user has turned on without its
  /// end stays as it is: they have made it work.
  void _hideKey(String name, JsonMap there, String address) {
    final shown = _entryOf(name)['url'];
    if (there['url'] == shown || address != _wholeOf(name)) return;
    _plan
      ..changeConfig([_section, name, 'url'], was: there['url'], now: shown)
      ..takeSecret(_trial, McpSettings.addressSecretOf(name));
  }

  static const String _signIn = 'authorization';

  JsonMap _headersOf(String name) =>
      tryDecodeJsonObject(
        _trial.secrets.collected[McpSettings.headersSecretOf(name)],
      ) ??
      const {};

  /// Whether 2.0.0 took the header with the sign-in of [name] for a token, and
  /// sent it as one.
  Future<bool> _isTokenAHeader(String name) async {
    final header = _headersOf(name)[_signIn];
    return header != null &&
        await _readSecret('mcp_token_$name') == '$header'.trim();
  }

  /// Without this note the token of [name] belongs to nobody.
  void _dropToken(String name) => _plan.meta['app.mcp.origin.$name'] = null;

  /// Gives a service that the user has turned on or off since then the headers
  /// that 2.0.0 lost.
  Future<void> _completeHeaders(String name) async {
    final headers = _headersOf(name);
    final note = 'app.${McpSettings.headersKeyOf(name)}';
    if (_home.meta.read(note) != null) return;
    final isTaken = await _isTokenAHeader(name);
    if (isTaken) _dropToken(name);
    final hasNoSignIn =
        !_hasAnswered(name) && await _readSecret('mcp_token_$name') == null;
    final kept = {
      for (final MapEntry(:key, :value) in headers.entries)
        if (key != _signIn || isTaken || hasNoSignIn) key: value,
    };
    if (kept.isEmpty) return;
    _plan.secrets[McpSettings.headersSecretOf(name)] = jsonEncode(kept);
    _plan.meta[note] = McpSettings.headersNote(
      Uri.parse('${_entryOf(name)['url']}'),
      kept.keys,
    );
  }
}
