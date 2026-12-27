import 'package:fc_core/fc_core.dart';

/// How many cards a machine may show to somebody who does not say yes.
///
/// A card that nobody wants is put away with a tap, and a machine that asks
/// again at once, in the name of another agent or about something else, could go
/// on until the user taps the wrong button.
final class CardPace {
  CardPace(this._clock);

  /// So many cards without a yes, and then none for [pause].
  static const int most = 8;
  static const Duration pause = Duration(minutes: 10);

  final Clock _clock;

  /// Per machine, since the last yes.
  final Map<String, List<Duration>> _shown = {};

  /// Whether [machineId] may show one more. If so, it counts as shown.
  bool takes(String machineId) {
    final now = _clock.elapsed();
    final shown = _shown[machineId] ??= [];
    shown.removeWhere((at) => now - at >= pause);
    if (shown.length >= most) return false;
    shown.add(now);
    return true;
  }

  /// The user agreed to something.
  void isWelcome(String machineId) => _shown.remove(machineId);
}
