import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform_call.dart';

/// Settings of the system that Flutter does not report.
@immutable
final class SystemSettings {
  const SystemSettings({
    this.nativeBars = false,
    this.reduceTransparency = false,
    this.crossFade = false,
    this.contrast = 0,
    this.wallpaper = const {},
  });

  factory SystemSettings.fromMap(Map<Object?, Object?> map) => SystemSettings(
    nativeBars: map['nativeBars'] == true,
    reduceTransparency: map['reduceTransparency'] == true,
    crossFade: map['crossFade'] == true,
    contrast: switch (map['contrast']) {
      final num value => value.toDouble(),
      _ => 0,
    },
    wallpaper: switch (map['wallpaper']) {
      final Map<Object?, Object?> colors => {
        for (final MapEntry(:key, :value) in colors.entries)
          if (key is String && value is int) key: value,
      },
      _ => const {},
    },
  );

  /// Whether bars of UIKit are attached above the Flutter view: iOS 26 and later,
  /// once the scene has installed them.
  final bool nativeBars;

  /// Settings, Accessibility, Display & Text Size, Reduce Transparency.
  final bool reduceTransparency;

  /// Settings, Accessibility, Motion, Prefer Cross-Fade Transitions.
  final bool crossFade;

  /// The contrast chosen on Android 14 and later, from 0 for the default to 1.
  final double contrast;

  /// Colors made by Android from the wallpaper, by the name of their role. Empty
  /// before Android 12.
  final Map<String, int> wallpaper;

  @override
  bool operator ==(Object other) =>
      other is SystemSettings &&
      other.nativeBars == nativeBars &&
      other.reduceTransparency == reduceTransparency &&
      other.crossFade == crossFade &&
      other.contrast == contrast &&
      mapEquals(other.wallpaper, wallpaper);

  @override
  int get hashCode =>
      Object.hash(nativeBars, reduceTransparency, crossFade, contrast);
}

/// Reads [SystemSettings] and follows their changes.
final class SystemSettingsReader {
  SystemSettingsReader() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('ai.flutterclaw/design/system');

  static SystemSettings _last = const SystemSettings();

  /// What the platform has said last. An app that is built later begins with it:
  /// its first frame cannot wait for another answer.
  static SystemSettings get last => _last;

  final ValueNotifier<SystemSettings> _settings = ValueNotifier(_last);
  bool _closed = false;

  ValueListenable<SystemSettings> get settings => _settings;

  /// Asks before there is an app that follows the changes, for [last].
  static Future<void> readAhead() async {
    if (await _read() case final map?) _last = SystemSettings.fromMap(map);
  }

  static Future<Map<Object?, Object?>?> _read() => askPlatform(
    _channel.invokeMapMethod<Object?, Object?>('get'),
    'reading the settings of the system',
  );

  /// For tests, each of which is a phone of its own.
  static void forget() => _last = const SystemSettings();

  /// Asks for the current values. Completes in any case; without an answer the
  /// defaults stay.
  Future<void> load() async => _apply(await _read());

  /// Tells the system's own bars, alerts and menus how the app looks, where that
  /// differs from the setting of the phone. A null [dark] follows the phone.
  void setAppearance({required bool? dark, required bool rightToLeft}) =>
      callPlatform(
        _channel.invokeMethod<void>('appearance', {
          'dark': dark,
          'rightToLeft': rightToLeft,
        }),
        'setting the appearance',
      );

  void close() {
    if (_closed) return;
    _closed = true;
    _channel.setMethodCallHandler(null);
    _settings.dispose();
  }

  void _apply(Map<Object?, Object?>? map) {
    if (map == null || _closed) return;
    _settings.value = _last = SystemSettings.fromMap(map);
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'changed') {
      throw MissingPluginException('No system event ${call.method}');
    }
    _apply(call.arguments as Map<Object?, Object?>?);
  }
}
