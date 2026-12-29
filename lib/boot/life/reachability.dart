import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_native/fc_native.dart' show NativeHold, NativeServiceUpkeep;
import 'package:logging/logging.dart';

import '../../host/phone_host.dart' show Availability;
import '../../local/this_phone.dart';
import '../../words/words.dart';

final Logger _log = Logger('app.reachability');

/// When the agents of this phone can be reached, by the setting `energy.mode`.
///
/// Without a choice of the user, the phone stays reachable once it has been set
/// up: with an agent and an account, a messenger or access from the network. The
/// notification of Android and the Live Activity of iOS say so and can end it.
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
/// charges, or while a messenger would lose messages otherwise. The edition for
/// Google Play leaves the second one out, because the store warns of apps that
/// keep phones awake for hours. There the user has to choose it.
NativeServiceUpkeep upkeepOf({
  required Object? reliability,
  required bool isFullEdition,
  required bool hasSocket,
  required bool isSaving,
}) => switch (reliability) {
  'maximum' => NativeServiceUpkeep(hold: NativeHold.always, pulseMinutes: 15),
  'saving' => NativeServiceUpkeep(hold: NativeHold.never, pulseMinutes: 30),
  _ => NativeServiceUpkeep(
    hold: isFullEdition && hasSocket && !isSaving
        ? NativeHold.always
        : NativeHold.whileCharging,
    pulseMinutes: 10,
  ),
};

/// Tells the host when and how to keep the phone reachable, and what to say
/// about it.
final class Reachability {
  Reachability(
    this._phone, {
    required this._isAndroid,
    required this._words,
    required this._language,
    required this._isFullEdition,
    required this._now,
    required this._setAvailability,
    required this._setUpkeep,
    required this._setText,
    required this._setPaused,
  });

  final ThisPhone _phone;
  final bool _isAndroid;
  final Words Function() _words;
  final Live<Object?> _language;
  final bool _isFullEdition;
  final DateTime Function() _now;
  final void Function(Availability availability) _setAvailability;
  final void Function(NativeServiceUpkeep upkeep) _setUpkeep;
  final void Function(String text) _setText;

  /// The agents do not work, and come back when they can.
  final void Function(bool isPaused) _setPaused;
  final List<StreamSubscription<Object?>> _listening = [];

  void start() {
    final connections = _phone.connections;
    for (final live in <Live<Object?>>[
      _phone.state,
      _phone.settings.all,
      _phone.channels.all,
      _phone.agents.all,
      _phone.accounts.all,
      _phone.energy,
      connections.status,
      connections.online,
      _language,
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
    _setText(_textOf(channels));
    _setUpkeep(
      upkeepOf(
        reliability: _phone.settings['energy.reliability'],
        isFullEdition: _isFullEdition,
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

  String _textOf(List<ChannelView> channels) {
    final words = _words();
    final others = _phone.connections.online.value.length;
    final names = [
      for (final channel in channels)
        if (channel.state == 'connected') channel.name,
      if (others > 0) words.noticeServiceClients(others),
    ];
    final links = names.isEmpty
        ? words.noticeServiceNoLinks
        : words.noticeServiceLinks(words.row(names));
    return _isAndroid ? links : [links, ?_lastOf(channels, words)].join('\n');
  }

  /// The lock screen has room for what the agents did last. No names of people
  /// and no texts, because whoever passes by can read it.
  String? _lastOf(List<ChannelView> channels, Words words) {
    ChannelView? last;
    for (final channel in channels) {
      final at = channel.lastActivityAt;
      if (at == null) continue;
      if (last == null || at.isAfter(last.lastActivityAt!)) last = channel;
    }
    if (last == null) return null;
    final when = When(
      words,
      _now(),
      is24Hours: PlatformDispatcher.instance.alwaysUse24HourFormat,
    );
    try {
      // Only the time: "today" would stand there tomorrow as well.
      final time = when.time(last.lastActivityAt!);
      return words.serverModeLast(words.serverFacts(last.name, time));
    } on Exception catch (error) {
      // The dates of the languages are not there yet, see `PhoneFormats`.
      _log.info('No time for the lock screen: ${error.runtimeType}');
      return null;
    }
  }

  Future<void> close() async {
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
