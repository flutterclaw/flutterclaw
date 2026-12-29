import 'package:fc_phone/fc_phone.dart' show HostMessenger, HostReport;

import '../../app/services/notices.dart';
import '../../app/services/outside.dart';
import '../../app/services/server_watch.dart';
import '../../local/this_phone.dart';

/// Puts together what the tool `host_status` tells an agent. In English, like
/// everything models read, and without a key, a number or an address.
Future<HostReport> makeHostReport({
  required ThisPhone phone,
  required Outside outside,
  required ServerWatch server,
  required Notices notices,
  required bool isAndroid,
}) async {
  final (run, stop, isFree) = await (
    outside.serviceRun(),
    outside.lastUnwantedStop(),
    outside.isFreeInBackground(),
  ).wait;
  final status = phone.connections.status.value;
  final energy = phone.energy.value;
  return HostReport(
    answers: switch (phone.settings['energy.mode']) {
      'open' => 'only while the app is open, because the owner chose so',
      'charging' when !isAndroid =>
        'only while the phone charges or the app is open. The owner has to '
            'open the app once after the charger was connected',
      'charging' => 'only while the phone charges or the app is open',
      _ when run != null && !isAndroid =>
        'always, until iOS needs the memory, the phone restarts or the owner '
            'swipes the app away. Then the owner has to open it once',
      _ when run != null => 'always',
      _ when !isAndroid =>
        'always, but iOS does not let the app work in the background now. It '
            'goes on when the owner opens it',
      _ => 'always, but the service of Android does not run now',
    },
    runningSince: run?.since,
    startedBy: switch (run?.start) {
      ServiceStart.app => 'the app was opened',
      ServiceStart.phoneOn => 'the phone was turned on',
      ServiceStart.update => 'the app was updated',
      ServiceStart.charger => 'the charger was connected',
      ServiceStart.recovery => 'the app found that it had been stopped',
      ServiceStart.system => 'Android ended the app and started it again',
      null => null,
    },
    gone: switch (run?.outage) {
      final outage? => (
        from: outage.from,
        to: outage.to,
        reason: switch (outage.reason) {
          OutageReason.phoneOff => 'the phone was off',
          OutageReason.update => 'the app was updated',
          OutageReason.memory => 'other apps needed the memory',
          OutageReason.failure => 'the app failed',
          OutageReason.system => 'Android stopped the app',
          OutageReason.unknown => null,
        },
      ),
      null => null,
    },
    ended: switch (stop) {
      final stop? => (
        at: stop.at,
        reason: switch (stop.reason) {
          StopReason.memory => 'other apps needed the memory',
          StopReason.failure => 'the app failed',
          StopReason.system => 'Android stopped it',
        },
      ),
      null => null,
    },
    isHeldBack: isFree == null ? null : !isFree,
    lastWokenAt: server.lastPulseAt,
    power: [?_power(energy, isAndroid: isAndroid)],
    messengers: [
      for (final channel in phone.channels.all.value)
        if (channel.isConfigured)
          HostMessenger(
            name: channel.name,
            state: channel.isEnabled
                ? channel.state.replaceAll('_', ' ')
                : 'paused by the owner',
            problem: channel.needsOwner ? channel.detail : null,
            lastMessageAt: channel.lastActivityAt,
            gaps: [
              for (final (:from, :to) in server.gapsOf(channel.id))
                (from: from, to: to, reason: null),
            ],
          ),
    ],
    accounts: [
      for (final account in phone.accounts.all.value)
        if (account.isConfigured)
          (
            name: account.name,
            // The kind and not the message, which quotes the company.
            problem: switch (account.problem?.failure.name) {
              final kind? => _spelled(kind),
              null => null,
            },
          ),
    ],
    reach: switch (status.reach) {
      GatewayReach.off => 'nowhere else',
      GatewayReach.loopback => 'apps on this phone only',
      GatewayReach.network => 'the local network and VPNs',
    },
    connectedApps: phone.connections.online.value.length,
    problems: [
      if (phone.storage.data.value.isFull)
        'The storage of the phone is full, so nothing can be stored.',
      if (notices.permission.value != NoticePermission.granted)
        'Notifications are not allowed: the owner does not hear of questions.',
      for (final port in status.ports)
        if (port.problem != null)
          'Another app uses port ${port.port}, so some apps cannot connect.',
    ],
  );
}

String? _power(PhoneEnergy energy, {required bool isAndroid}) =>
    switch (energy.reason) {
      EnergyReason.usual || EnergyReason.charging => null,
      EnergyReason.lowPowerMode =>
        '${isAndroid ? 'Battery saver' : 'Low Power Mode'} is on: routines may '
            'wait.',
      EnergyReason.lowBattery => 'The battery is low: routines may wait.',
      EnergyReason.warm => 'The phone is warm and works more slowly.',
      EnergyReason.emptyBattery =>
        'The battery is almost empty: only new messages are answered.',
      EnergyReason.overheated =>
        'The phone is too hot: only new messages are answered.',
    };

/// "rateLimit" as "rate limit".
String _spelled(String name) => name.replaceAllMapped(
  RegExp('[A-Z]'),
  (letter) => ' ${letter[0]!.toLowerCase()}',
);
