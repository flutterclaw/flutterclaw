import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../api/fleet.dart' show SignInWay;
import '../api/live.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../ports/memory.dart';
import 'line.dart';

/// What a Hermes server says about itself, remembered for the next start.
final class InfoBook {
  InfoBook({
    required this._line,
    required this._memory,
    required this._machineId,
    required this._fallbackName,
    required this._userName,
    required this._asksForHost,
    required this._address,
  }) {
    final fact = _memory.fact(_machineId, _fact);
    _host = fact?.text('host');
    _version = fact?.text('version');
    _isCanonical = fact?.boolean('canonical');
    _hasBrowser = fact?.boolean('browser');
    _info = LiveValue(_build());
  }

  static const String _fact = 'hermes.info';
  static final Logger _log = Logger('fc.client.hermes.info');

  /// What servers of every age can do.
  static const Set<Ability> _everywhere = {
    Ability.steer,
    Ability.branch,
    Ability.renameChat,
    Ability.archiveChat,
    Ability.deleteChat,
    Ability.search,
    Ability.attachments,
    Ability.chooseModel,
    Ability.chooseEffort,
    Ability.compact,
    Ability.commands,
    Ability.routines,
    Ability.editRoutines,
    Ability.skills,
    Ability.toggleSkills,
  };

  /// What needs a server that owns its sessions.
  static const Set<Ability> _canonicalOnly = {
    Ability.queue,
    Ability.edit,
    Ability.pinChat,
    Ability.markUnread,
    Ability.export,
  };

  final HermesLine _line;
  final ClientMemory _memory;
  final String _machineId;

  /// Where neither the user nor the server gives a name.
  final String _fallbackName;

  /// Null for the server on this phone.
  final String? _address;

  /// Whether the computer is worth asking for its name.
  final bool _asksForHost;

  String? _userName;
  String? _host;
  String? _version;
  bool? _isCanonical;

  /// Whether one can sign in with a browser.
  bool? _hasBrowser;
  Trouble? _warning;
  late final LiveValue<MachineInfo> _info;

  Live<MachineInfo> get info => _info;

  set userName(String? value) {
    _userName = value;
    _info.value = _build();
  }

  /// See [MachineInfo.warning].
  set warning(Trouble? value) {
    _warning = value;
    _info.value = _build();
  }

  /// Takes what the connection has just announced, then asks for the rest.
  Future<void> connected(HermesReady ready) async {
    _isCanonical = ready.isCanonical;
    _publish();
    try {
      final status = await HermesServerProbe.read(_line.api.client.transport);
      if (status.version.isNotEmpty) _version = status.version;
      _hasBrowser = status.requiresSignIn && status.supportsBrowserSignIn;
      _publish();
    } on Object catch (error) {
      _log.info('Could not read the version: ${error.runtimeType}');
    }
    if (!_asksForHost || _userName != null || _host != null) return;
    try {
      _host = (await _line.read('/api/system/stats')).text('hostname');
      _publish();
    } on Object catch (error) {
      _log.info('Could not read the name: ${error.runtimeType}');
    }
  }

  void _publish() {
    _info.value = _build();
    _memory.setFact(_machineId, _fact, {
      'host': ?_host,
      'version': ?_version,
      'canonical': ?_isCanonical,
      'browser': ?_hasBrowser,
    });
  }

  MachineInfo _build() => MachineInfo(
    name: _userName ?? _host ?? _fallbackName,
    version: _version,
    abilities: switch (_isCanonical) {
      null => const {},
      true => const {..._everywhere, ..._canonicalOnly},
      false => _everywhere,
    },
    warning: _warning,
    address: _address,
    signInWays: switch (_hasBrowser) {
      _ when _address == null => const [],
      null => const [],
      true => const [SignInWay.browser, SignInWay.key],
      false => const [SignInWay.key],
    },
  );

  void close() => _info.close();
}
