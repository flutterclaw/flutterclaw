import 'dart:async';

import 'package:fc_native/fc_native.dart' show NativeStatus;
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../app/services/notices.dart' show Live;
import '../app/state/preferences.dart';

final Logger _log = Logger('host.permissions');

/// The permissions an agent needed while the app was not open, for example
/// because it was asked in a messenger. The system can only ask on the screen,
/// so the user is told, and is asked as soon as the app is there.
final class PermissionWishes {
  PermissionWishes({
    required this._phone,
    required Preferences preferences,
    required this._status,
    required this._tell,
    required this._takeBack,
  }) : _kept = preferences.text('permissions.wanted') {
    _foreground = _status.changes.listen((_) => unawaited(_ask()));
    unawaited(_ask());
  }

  final Phone _phone;
  final Preference<String?> _kept;
  final Live<NativeStatus?> _status;
  final void Function(PhoneAbility ability) _tell;
  final void Function() _takeBack;
  late final StreamSubscription<void> _foreground;
  bool _isAsking = false;

  List<PhoneAbility> get _wanted {
    final names = PhoneAbility.values.asNameMap();
    return [for (final name in (_kept.value ?? '').split(',')) ?names[name]];
  }

  set _wanted(List<PhoneAbility> abilities) => _kept.value = abilities.isEmpty
      ? null
      : abilities.map((ability) => ability.name).join(',');

  void add(PhoneAbility ability) {
    _wanted = [
      ...{..._wanted, ability},
    ];
    _tell(ability);
  }

  Future<void> _ask() async {
    if (_isAsking || !(_status.value?.isForeground ?? false)) return;
    _isAsking = true;
    try {
      for (var left = _wanted; left.isNotEmpty; left = _wanted) {
        final ability = left.first;
        // Forgotten first: a question the user puts off is not asked for ever.
        _wanted = [...left.skip(1)];
        _takeBack();
        try {
          if (ability == PhoneAbility.health) {
            // One category may be shared and another not asked about yet. The
            // system shows only what it has not asked.
            await _phone.health.request(read: _phone.health.readable);
          } else if (_phone.switchOf(ability) != null) {
            await _phone.showWayTo(ability);
          } else if (_phone.permission(ability) == PermissionState.notAsked) {
            await _phone.request(ability);
          }
        } on Object catch (error) {
          _log.warning(
            'Could not ask for ${ability.name}: ${error.runtimeType}',
          );
        }
      }
    } finally {
      _isAsking = false;
    }
  }

  Future<void> close() => _foreground.cancel();
}
