import 'package:fc_phone/fc_phone.dart';

/// Where the permission of one ability is read and asked for.
abstract interface class PermissionSource {
  /// What the system says now. Shows nothing.
  Future<PermissionState> check();

  /// Shows the question of the system if it has one left. The answer
  /// [PermissionState.denied] means that the user said no.
  Future<PermissionState> request();

  /// Why the switch that stands for the permission was off at the last [check].
  /// Null when it was on, and where there is a question instead of a switch.
  SwitchState? get switchState;
}

/// A permission that is a switch in the settings of the system. A request opens
/// the page that helps now, and the check after the return tells what the user
/// did there. That a page was opened is no refusal.
final class SwitchPermissionSource implements PermissionSource {
  SwitchPermissionSource({required this._read, required this._open});

  /// Null when it is on.
  final Future<SwitchState?> Function() _read;
  final Future<void> Function() _open;

  @override
  SwitchState? switchState;

  @override
  Future<PermissionState> check() async =>
      switch (switchState = await _read()) {
        null => PermissionState.granted,
        SwitchState.off || SwitchState.locked => PermissionState.notAsked,
        SwitchState.blocked => PermissionState.denied,
      };

  @override
  Future<PermissionState> request() async {
    final state = await check();
    if (state == PermissionState.notAsked) await _open();
    return state;
  }
}

final class CallbackPermissionSource implements PermissionSource {
  const CallbackPermissionSource({
    required this._check,
    required this._request,
  });

  final Future<PermissionState> Function() _check;
  final Future<PermissionState> Function() _request;

  @override
  SwitchState? get switchState => null;

  @override
  Future<PermissionState> check() => _check();

  @override
  Future<PermissionState> request() => _request();
}
