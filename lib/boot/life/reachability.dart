import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_native/fc_native.dart' show NativeHold, NativeServiceUpkeep;
import 'package:logging/logging.dart';

import '../../features/this_phone/reach.dart';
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

/// Tells the host when and how to keep the phone reachable, and what to say
/// about it.
final class Reachability {
  Reachability(
    this._phone, {
    required this._isAndroid,
    required this._words,
    required this._language,
    required this._served,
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

  /// Whether the service runs that lets the phone answer.
  final Live<bool> _served;
  DateTime? _servedSince;
  final DateTime Function() _now;
  final void Function(Availability availability) _setAvailability;
  final void Function(NativeServiceUpkeep upkeep) _setUpkeep;
  final void Function(String text, String? details) _setText;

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
    _listening.add(
      _served.changes.listen((_) {
        _noteService();
        _review();
      }),
    );
    _noteService();
    _review();
  }

  void _noteService() => _servedSince = _served.value ? _now() : null;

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
    final text = _textOf(channels);
    _setText(text, _isAndroid ? _detailsOf(text) : null);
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

  /// What the notification of Android says when it is opened up. Each line stays
  /// true until something else changes, so a day has its date and not its name.
  String? _detailsOf(String text) {
    final words = _words();
    final address = Reach(_phone.connections.status.value)
        .addressFor(GatewayPort.hermes);
    final details = [
      text,
      if (address != null) words.noticeServiceAddress(address),
      ?_since(words),
    ];
    return details.length == 1 ? null : details.join('\n');
  }

  String? _since(Words words) {
    final since = _servedSince;
    if (since == null) return null;
    final when = _when(words);
    return _formatted(
      () => words.serverSince(
        words.whenDayAt(when.date(since), when.time(since)),
      ),
    );
  }

  When _when(Words words) => When(
    words,
    _now(),
    is24Hours: PlatformDispatcher.instance.alwaysUse24HourFormat,
  );

  /// Null while the dates of the languages are not there yet, see
  /// `PhoneFormats`.
  static String? _formatted(String Function() text) {
    try {
      return text();
    } on Exception catch (error) {
      _log.info('No time for the notice: ${error.runtimeType}');
      return null;
    }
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
    // Only the time: "today" would stand there tomorrow as well.
    return _formatted(
      () => words.serverModeLast(
        words.serverFacts(last!.name, _when(words).time(last.lastActivityAt!)),
      ),
    );
  }

  Future<void> close() async {
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
