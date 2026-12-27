import 'dart:async';

import '../../host/phone_host.dart' show Availability;
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// When the agents of this phone can be reached, by the setting `energy.mode`.
///
/// Without a choice of the user, the phone stays reachable once they have
/// connected a messenger or opened it to their network, because that is what
/// both are for. The notification of Android says so and can end it. iOS does
/// not let an app be reached all the time.
Availability availabilityOf({
  required Object? mode,
  required bool isAndroid,
  required bool isExpected,
}) => switch (mode) {
  'charging' => Availability.whileCharging,
  'always' when isAndroid => Availability.always,
  'open' || 'always' => Availability.whenOpen,
  _ when isAndroid && isExpected => Availability.always,
  _ => Availability.whenOpen,
};

/// Tells the host when to keep the phone reachable, and what to say about it.
final class Reachability {
  Reachability(
    this._phone, {
    required this._isAndroid,
    required this._words,
    required this._language,
    required this._setAvailability,
    required this._setText,
  });

  final ThisPhone _phone;
  final bool _isAndroid;
  final Words Function() _words;
  final Live<Object?> _language;
  final void Function(Availability availability) _setAvailability;
  final void Function(String text) _setText;
  final List<StreamSubscription<Object?>> _listening = [];

  void start() {
    final connections = _phone.connections;
    for (final live in <Live<Object?>>[
      _phone.state,
      _phone.settings.all,
      _phone.channels.all,
      connections.status,
      connections.online,
      _language,
    ]) {
      _listening.add(live.changes.listen((_) => _review()));
    }
    _review();
  }

  void _review() {
    // Before that the lists are empty, and a service that the system has
    // started is left alone.
    if (_phone.state.value is! PhoneReady) return;
    final channels = _phone.channels.all.value;
    _setText(_textOf(channels));
    _setAvailability(
      availabilityOf(
        mode: _phone.settings['energy.mode'],
        isAndroid: _isAndroid,
        isExpected:
            channels.any(
              (channel) => channel.isConfigured && channel.isEnabled,
            ) ||
            _phone.connections.status.value.reach == GatewayReach.network,
      ),
    );
  }

  String _textOf(List<ChannelView> channels) {
    final words = _words();
    final others = _phone.connections.online.value.length;
    final names = [
      for (final channel in channels)
        if (channel.state == 'connected') channel.name,
      if (others > 0) words.noticeServiceClients(others),
    ];
    return names.isEmpty
        ? words.noticeServiceNoLinks
        : words.noticeServiceLinks(names.join(', '));
  }

  Future<void> close() async {
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
