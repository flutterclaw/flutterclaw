import 'dart:async';

import '../api/energy.dart';
import '../api/host.dart';
import 'energy_policy.dart';

/// Applies the [EnergyPolicy] to the phone.
///
/// It has neither a timer nor a subscription of its own: the state is worked
/// out when somebody reads it, and [changes] listens to the phone only while
/// somebody listens to it.
final class LocalEnergy implements EnergyService {
  LocalEnergy(this._host);

  final HostServices _host;
  DeviceStatus? _seen;
  BatteryBand _battery = BatteryBand.fine;
  late EnergyState _state;

  @override
  EnergyState get state {
    final status = _host.status;
    if (!identical(status, _seen)) {
      _battery = EnergyPolicy.bandOf(status, before: _battery);
      _state = EnergyPolicy.stateOf(status, _battery);
      _seen = status;
    }
    return _state;
  }

  @override
  late final Stream<EnergyState> changes = Stream.multi((listener) {
    var last = state;
    final subscription = _host.statusChanges.listen((_) {
      final now = state;
      if (now == last) return;
      last = now;
      listener.addSync(now);
    }, onDone: listener.close);
    listener.onCancel = subscription.cancel;
  }, isBroadcast: true);
}
