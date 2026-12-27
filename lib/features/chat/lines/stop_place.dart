import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

import '../composer/draft_desk.dart';

/// Where the button is that stops the agent: true while the round button of the
/// composer does that. Otherwise the line that tells what the agent does has one,
/// so that there is always exactly one.
final class StopPlace extends ChangeNotifier implements ValueListenable<bool> {
  StopPlace(this._handle, this._desk) {
    _desk.controller.addListener(_look);
    _desk.editing.addListener(_look);
    _details = _handle.details.changes.listen((_) => _look());
  }

  final ChatHandle _handle;
  final DraftDesk _desk;
  late final StreamSubscription<ChatDetails> _details;

  bool _isDictating = false;
  late bool _isBelow = _find();

  @override
  bool get value => _isBelow;

  /// What is written down while the user speaks covers the button.
  set isDictating(bool value) {
    _isDictating = value;
    _look();
  }

  bool _find() =>
      !_isDictating &&
      !_handle.details.value.isReadOnly &&
      _desk.editing.value == null &&
      _desk.controller.draft.isEmpty;

  void _look() {
    final isBelow = _find();
    if (isBelow == _isBelow) return;
    _isBelow = isBelow;
    notifyListeners();
  }

  @override
  void dispose() {
    _desk.controller.removeListener(_look);
    _desk.editing.removeListener(_look);
    unawaited(_details.cancel());
    super.dispose();
  }
}
