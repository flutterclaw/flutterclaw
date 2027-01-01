import 'package:fc_phone/fc_phone.dart' show PermissionState, Phone;

import 'may_tool.dart';

/// Whether the system lets the app do what [tool] is for. It asks only while
/// somebody looks at the app, and nobody does when a routine runs, so it asks now.
Future<bool> systemAllows(Phone phone, MayTool tool) async {
  final ability = tool.ability;
  if (ability == null) return true;
  if (phone.permission(ability) == PermissionState.notAsked) {
    await phone.request(ability);
  }
  return switch (phone.permission(ability)) {
    PermissionState.notAsked || PermissionState.denied => false,
    PermissionState.limited || PermissionState.granted => true,
  };
}

/// Whether the user does not let the app do what [tool] is for. Only the settings
/// of the phone can change that.
bool isRefusedBySystem(Phone phone, MayTool tool) => switch (tool.ability) {
  final ability? => phone.permission(ability) == PermissionState.denied,
  null => false,
};
