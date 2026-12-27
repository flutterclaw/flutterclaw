import 'package:fc_phone/fc_phone.dart';

/// Where the permission of one ability is read and asked for.
abstract interface class PermissionSource {
  /// What the system says now. Shows nothing.
  Future<PermissionState> check();

  /// Shows the question of the system if it has one left. The answer
  /// [PermissionState.denied] means that the user said no.
  Future<PermissionState> request();
}

final class CallbackPermissionSource implements PermissionSource {
  const CallbackPermissionSource({
    required this._check,
    required this._request,
  });

  final Future<PermissionState> Function() _check;
  final Future<PermissionState> Function() _request;

  @override
  Future<PermissionState> check() => _check();

  @override
  Future<PermissionState> request() => _request();
}
