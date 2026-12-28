import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live;

import '../../app/navigation/app_navigator.dart';
import '../../app/state/preferences.dart';

/// Somebody who comes back later than this begins at the beginning.
const Duration _stillThere = Duration(hours: 1);

/// What the app opens with. A user who was here a moment ago, when the system
/// ended the app behind their back, finds it as they left it. One who has deleted
/// everything begins as in a new app, also if the app has not finished it.
Place firstPlace(
  Preferences preferences, {
  required DateTime now,
  bool isErasing = false,
}) {
  if (isErasing || !preferences.isWelcomed.value) {
    return const Place(covers: [WelcomeCover()]);
  }
  final last = Uri.tryParse(preferences.lastPlace.value ?? '');
  final away = now.millisecondsSinceEpoch - preferences.leftAt.value;
  if (last == null || away < 0 || away > _stillThere.inMilliseconds) {
    return const Place();
  }
  return Place.fromUri(last).restored;
}

/// Writes down where the user is when they leave.
final class PlaceKeeper {
  PlaceKeeper({
    required this._navigator,
    required this._preferences,
    required this._isVisible,
    required this._now,
  });

  final AppNavigator _navigator;
  final Preferences _preferences;
  final Live<bool> _isVisible;
  final DateTime Function() _now;
  late final StreamSubscription<bool> _news;

  void start() => _news = _isVisible.changes.listen((isVisible) {
    if (isVisible) return;
    _preferences.lastPlace.value = '${_navigator.chosenPlace.restored.toUri()}';
    _preferences.leftAt.value = _now().millisecondsSinceEpoch;
  });

  Future<void> close() => _news.cancel();
}
