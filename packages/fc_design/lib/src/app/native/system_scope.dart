import 'package:flutter/widgets.dart';

import 'system_settings.dart';

/// Makes the settings of the system available below. `FcApp` inserts it.
class SystemScope extends InheritedWidget {
  const SystemScope({required this.settings, required super.child, super.key});

  final SystemSettings settings;

  static SystemSettings settingsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SystemScope>()?.settings ??
      const SystemSettings();

  @override
  bool updateShouldNotify(SystemScope oldWidget) =>
      settings != oldWidget.settings;
}
