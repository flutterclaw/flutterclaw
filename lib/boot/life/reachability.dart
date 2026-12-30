import 'dart:async';

import 'package:fc_native/fc_native.dart' show NativeHold, NativeServiceUpkeep;

import '../../host/phone_host.dart' show Availability;
import '../../local/this_phone.dart';

/// When the agents of this phone can be reached, by the setting `energy.mode`.
///
/// Without a choice of the user, the phone stays reachable once it has been set
/// up: with an agent and an account, a messenger or access from the network. The
/// notification of Android and the Live Activity of iOS show it.
Availability availabilityOf({required Object? mode, required bool isSetUp}) =>
    switch (mode) {
      'charging' => Availability.whileCharging,
      'always' => Availability.always,
      'open' => Availability.whenOpen,
      _ when isSetUp => Availability.always,
      _ => Availability.whenOpen,
    };

/// How the service keeps its connections alive, by `energy.reliability`.
///
/// Awake costs battery, so without a choice the phone stays awake only while it
/// charges, or while a messenger would lose messages otherwise.
NativeServiceUpkeep upkeepOf({
  required Object? reliability,
  required bool hasSocket,
  required bool isSaving,
}) => switch (reliability) {
  'maximum' => NativeServiceUpkeep(hold: NativeHold.always, pulseMinutes: 15),
  'saving' => NativeServiceUpkeep(hold: NativeHold.never, pulseMinutes: 30),
  _ => NativeServiceUpkeep(
    hold: hasSocket && !isSaving ? NativeHold.always : NativeHold.whileCharging,
    pulseMinutes: 10,
  ),
};

/// Tells the host when and how to keep the phone reachable.
final class Reachability {
  Reachability(
    this._phone, {
    required this._setAvailability,
    required this._setUpkeep,
    required this._setPaused,
  });

  final ThisPhone _phone;
  final void Function(Availability availability) _setAvailability;
  final void Function(NativeServiceUpkeep upkeep) _setUpkeep;

  /// The agents do not work, and come back when they can.
  final void Function(bool isPaused) _setPaused;
  final List<StreamSubscription<Object?>> _listening = [];

  void start() {
    for (final live in <Live<Object?>>[
      _phone.state,
      _phone.settings.all,
      _phone.channels.all,
      _phone.agents.all,
      _phone.accounts.all,
      _phone.energy,
      _phone.connections.status,
    ]) {
      _listening.add(live.changes.listen((_) => _review()));
    }
    _review();
  }

  void _review() {
    switch (_phone.state.value) {
      case PhoneReady():
        break;
      case PhoneBroken():
        // The service stays, or nothing would bring the agents back while
        // nobody looks. There is no connection for which to be awake.
        _setPaused(true);
        _setUpkeep(
          NativeServiceUpkeep(hold: NativeHold.never, pulseMinutes: 15),
        );
        return;
      case PhoneStarting() || PhoneMovingIn():
        // The lists are empty, and a service that the system has started is
        // left alone.
        return;
    }
    _setPaused(false);
    final channels = _phone.channels.all.value;
    final inUse = channels.where(
      (channel) => channel.isConfigured && channel.isEnabled,
    );
    _setUpkeep(
      upkeepOf(
        reliability: _phone.settings['energy.reliability'],
        // One that waits for the user has no connection to be awake for.
        hasSocket: inUse.any(
          (channel) =>
              messengersOnSockets.contains(channel.id) &&
              channel.state != 'needs_attention',
        ),
        isSaving: _phone.energy.value.isSaving,
      ),
    );
    _setAvailability(
      availabilityOf(
        mode: _phone.settings['energy.mode'],
        isSetUp:
            _hasAgentAndAccount ||
            inUse.isNotEmpty ||
            _phone.connections.status.value.reach == GatewayReach.network,
      ),
    );
  }

  bool get _hasAgentAndAccount =>
      _phone.agents.all.value.isNotEmpty &&
      _phone.accounts.all.value.any((account) => account.isConfigured);

  Future<void> close() async {
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
