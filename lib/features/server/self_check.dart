import 'package:fc_phone/fc_phone.dart' show Phone;

import '../../app/services/notices.dart';
import '../../app/services/outside.dart';
import '../../app/services/server_watch.dart';
import '../../local/this_phone.dart';
import '../this_phone/reach.dart';
import 'finding.dart';
import 'power_mode.dart';

export 'finding.dart';

/// Looks whether everything works that others need to reach the agents of this
/// phone. Every look asks anew and changes nothing.
final class SelfCheck {
  const SelfCheck({
    required this._phone,
    required this._outside,
    required this._notices,
    required this._server,
    required this._readings,
    required this._now,
    required this._isAndroid,
  });

  final ThisPhone _phone;
  final Outside _outside;
  final Notices _notices;
  final ServerWatch _server;
  final Phone _readings;
  final DateTime Function() _now;
  final bool _isAndroid;

  /// The lines, in the order in which a problem of one causes others.
  List<CheckLine> get lines => [
    CheckLine.running,
    CheckLine.account,
    CheckLine.messengers,
    CheckLine.gateway,
    if (_isAndroid) CheckLine.battery,
    CheckLine.notices,
    if (_isAndroid && PowerMode.of(_phone.settings).isOn) CheckLine.pulse,
    CheckLine.space,
  ];

  /// Longer than two of the longest pauses between two looks at the connections,
  /// also when the phone sleeps deeply.
  static const Duration latePulse = Duration(minutes: 75);

  /// Below it Android and iOS begin to end apps and to refuse files.
  static const int littleSpace = 500 << 20;

  Future<Finding> look(CheckLine line) => switch (line) {
    CheckLine.running => _running(),
    CheckLine.account => _account(),
    CheckLine.messengers => Future.value(_messengers()),
    CheckLine.gateway => _gateway(),
    CheckLine.battery => _battery(),
    CheckLine.notices => Future.value(_notified()),
    CheckLine.pulse => _pulse(),
    CheckLine.space => _space(),
  };

  Future<Finding> _running() async {
    if (!_isAndroid) {
      return const Finding.note(WhatIsFound.runsWhileOpen, fix: Fix.serverMode);
    }
    final mode = PowerMode.of(_phone.settings);
    if (!mode.isOn) {
      return const Finding.note(WhatIsFound.turnedOff, fix: Fix.turnOn);
    }
    final run = await _outside.serviceRun();
    return switch (run) {
      final run? => Finding.good(WhatIsFound.runsSince, at: run.since),
      null when !mode.isDue(_server.condition.value) => const Finding.good(
        WhatIsFound.waitsForCharger,
      ),
      null => const Finding.bad(WhatIsFound.runsNot, fix: Fix.start),
    };
  }

  Future<Finding> _account() async {
    final accounts = _phone.accounts.all.value
        .where((account) => account.isConfigured)
        .toList();
    if (accounts.isEmpty) {
      return const Finding.bad(WhatIsFound.noAccount, fix: Fix.addAccount);
    }
    final answering = <String>[];
    Finding? problem;
    await [for (final account in accounts) _ask(account, answering)].wait
        .then((found) => problem = found.nonNulls.firstOrNull);
    if (problem case final problem?) return problem;
    return Finding.good(WhatIsFound.accountsAnswer, names: answering);
  }

  Future<Finding?> _ask(ProviderView account, List<String> answering) async {
    var now = account;
    try {
      now = await _phone.accounts.check(account.id);
      if (now.problem == null) {
        answering.add(account.name);
        return null;
      }
    } on Trouble catch (trouble) {
      if (!_isAboutAccount(trouble.kind)) {
        return Finding.bad(
          WhatIsFound.accountAway,
          names: [account.name],
          fix: Fix.account,
          about: account.id,
        );
      }
    }
    return Finding.bad(
      WhatIsFound.accountRefused,
      names: [account.name],
      account: now,
      fix: Fix.account,
      about: account.id,
    );
  }

  static bool _isAboutAccount(TroubleKind kind) => const {
    TroubleKind.rejected,
    TroubleKind.signedOut,
    TroubleKind.signInNeeded,
  }.contains(kind);

  Finding _messengers() {
    final inUse = _phone.channels.all.value
        .where((channel) => channel.isConfigured && channel.isEnabled)
        .toList();
    if (inUse.isEmpty) {
      return const Finding.note(WhatIsFound.noMessenger, fix: Fix.messengers);
    }
    for (final channel in inUse) {
      if (channel.needsOwner) {
        return Finding.bad(
          WhatIsFound.messengerBroken,
          messenger: channel,
          fix: Fix.messenger,
          about: channel.id,
        );
      }
    }
    for (final channel in inUse) {
      if (channel.state != 'connected') {
        return Finding.note(
          WhatIsFound.messengerLost,
          names: [channel.name],
          fix: Fix.messenger,
          about: channel.id,
        );
      }
    }
    final gaps = inUse.fold(
      0,
      (sum, channel) => sum + _server.gapsOf(channel.id).length,
    );
    return Finding.good(
      WhatIsFound.messengersConnected,
      names: [for (final channel in inUse) channel.name],
      count: gaps,
    );
  }

  Future<Finding> _gateway() async {
    final reach = Reach(_phone.connections.status.value);
    final port = reach.portOf(GatewayPort.hermes);
    if (reach.status.reach == GatewayReach.off || port == null) {
      return const Finding.note(WhatIsFound.gatewayOff, fix: Fix.connections);
    }
    if (port.problem != null) {
      return Finding.bad(
        WhatIsFound.portTaken,
        count: port.port,
        fix: Fix.connections,
      );
    }
    if (reach.isAlone) {
      return const Finding.note(WhatIsFound.gatewayAlone, fix: Fix.connections);
    }
    final address =
        reach.addressFor(GatewayPort.hermes) ?? 'http://127.0.0.1:${port.port}';
    if (!await _server.answersAt(Uri.parse(address))) {
      return Finding.bad(
        WhatIsFound.gatewayDead,
        names: [address],
        fix: Fix.connections,
      );
    }
    return reach.isOpen
        ? Finding.good(WhatIsFound.gatewayAnswers, names: [address])
        : const Finding.good(WhatIsFound.gatewayHere);
  }

  Future<Finding> _battery() async =>
      await _outside.isFreeInBackground() == false
      ? const Finding.bad(WhatIsFound.heldBack, fix: Fix.battery)
      : const Finding.good(WhatIsFound.leftAlone);

  Finding _notified() => _notices.permission.value == NoticePermission.granted
      ? const Finding.good(WhatIsFound.noticesOn)
      : const Finding.bad(WhatIsFound.noticesOff, fix: Fix.notices);

  Future<Finding> _pulse() async {
    final run = await _outside.serviceRun();
    // Nothing has to wake a phone that serves nobody.
    if (run == null) return const Finding.good(WhatIsFound.pulseYoung);
    final last = _server.lastPulseAt;
    final isLate = _now().difference(last ?? run.since) > latePulse;
    if (!isLate) {
      return last == null
          ? const Finding.good(WhatIsFound.pulseYoung)
          : Finding.good(WhatIsFound.pulseOnTime, at: last);
    }
    return Finding.bad(
      last == null ? WhatIsFound.pulseNever : WhatIsFound.pulseLate,
      at: last ?? run.since,
      fix: Fix.systemSettings,
    );
  }

  Future<Finding> _space() async {
    if (_phone.storage.data.value.isFull) {
      return const Finding.bad(WhatIsFound.spaceFull, fix: Fix.space);
    }
    int? free;
    try {
      free = (await _readings.readings()).storageFree;
    } on Exception {
      free = null;
    }
    return switch (free) {
      null => const Finding.good(WhatIsFound.spaceUnknown),
      < littleSpace => Finding.bad(
        WhatIsFound.spaceLow,
        count: free,
        fix: Fix.space,
      ),
      _ => Finding.good(WhatIsFound.spaceFine, count: free),
    };
  }
}
