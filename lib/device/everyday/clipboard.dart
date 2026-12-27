import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart' as system;

import '../permissions/guard.dart';
import 'on_screen.dart';

/// The text of the clipboard. iOS asks the user every time when another app has
/// put it there.
final class PhoneClipboard implements Clipboard {
  const PhoneClipboard({required this._isOnScreen});

  final bool Function() _isOnScreen;

  @override
  Future<String?> read() => guard('read the clipboard', () async {
    // Android answers an app in the background as if there were nothing.
    requireScreen(_isOnScreen(), 'read the clipboard');
    final data = await system.Clipboard.getData(system.Clipboard.kTextPlain);
    final text = data?.text;
    return text == null || text.isEmpty ? null : text;
  });

  @override
  Future<void> write(String text) => guard(
    'write to the clipboard',
    () => system.Clipboard.setData(system.ClipboardData(text: text)),
  );
}
