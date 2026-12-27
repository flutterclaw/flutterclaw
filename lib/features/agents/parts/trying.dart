import 'package:fc_design/fc_design.dart' show FcHaptics;
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../local/this_phone.dart';

/// For the button a sheet or a step ends with. Why it did not work stands above
/// it, where it can be pressed again at once: a notice would cover it.
mixin Trying<W extends StatefulWidget> on State<W> {
  /// Why the last attempt did not work.
  Trouble? trouble;

  /// Whether one is at work.
  bool isTrying = false;

  /// Completes with whether [action] worked. While one is at work, another does
  /// nothing.
  Future<bool> tryTo(Future<void> Function() action) async {
    if (isTrying) return false;
    setState(() => isTrying = true);
    Trouble? trouble;
    try {
      await action();
    } on Exception catch (error, trace) {
      trouble = troubleOf(error, trace);
      FcHaptics.failed();
    }
    if (mounted) {
      setState(() {
        isTrying = false;
        this.trouble = trouble;
      });
    }
    return trouble == null;
  }
}
