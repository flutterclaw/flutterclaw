import 'dart:convert';

import 'package:fc_client/fc_client.dart';

import '../../state/preferences.dart';

/// The models that were used last on each machine, so that the way back to one
/// is short. Kept on this phone.
final class RecentModels {
  const RecentModels(this._preferences, this._machineId);

  /// As many are shown.
  static const int shown = 3;

  /// Some of them are in use or recommended, and so shown elsewhere.
  static const int _kept = 8;

  final Preferences _preferences;
  final String _machineId;

  Preference<String?> get _saved =>
      _preferences.text('recent_models_$_machineId');

  /// Ids of the models, the last one first.
  List<String> get ids {
    try {
      if (jsonDecode(_saved.value ?? '[]') case final List<Object?> ids) {
        return ids.whereType<String>().toList();
      }
    } on FormatException {
      // A damaged list is no reason to show no models.
    }
    return const [];
  }

  /// [chosen] takes the place of [before], which the user may want back.
  void add(ModelOption chosen, {ModelOption? before}) {
    final ids = {chosen.id, ?before?.id, ...this.ids};
    _saved.value = jsonEncode(ids.take(_kept).toList());
  }
}
