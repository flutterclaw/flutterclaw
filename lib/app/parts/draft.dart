import 'dart:async';

import 'package:flutter/foundation.dart';

/// What the user has changed but is not saved yet, to be shown at once.
///
/// Changes made while one is being saved are kept and saved after it, also when
/// the page is left meanwhile. So no tap is lost, and none undoes another.
final class Draft<T extends Object> extends ValueNotifier<T?> {
  Draft(this._save) : super(null);

  /// Saves and completes with whether it worked. It never throws. After a failure
  /// everything is shown again as it is stored.
  final Future<bool> Function(T wish) _save;

  T? _wish;
  Future<bool>? _run;
  bool _isGone = false;

  /// Completes when this has been saved, with whether it worked.
  Future<bool> want(T next) {
    _show(next);
    return _run ??= _saveAll().whenComplete(() {
      _run = null;
      _show(null);
    });
  }

  Future<bool> _saveAll() async {
    while (true) {
      final wish = _wish!;
      final worked = await _save(wish);
      if (!worked || identical(wish, _wish)) return worked;
    }
  }

  void _show(T? wish) {
    _wish = wish;
    if (!_isGone) value = wish;
  }

  @override
  void dispose() {
    _isGone = true;
    super.dispose();
  }
}
