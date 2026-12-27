import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/button.dart';
import '../../controls/haptics.dart';
import '../../foundation/icons.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';

/// Copies [text] and says so for a moment by turning into a checkmark.
class CopyButton extends StatefulWidget {
  const CopyButton({required this.text, super.key});

  /// Read when it is pressed.
  final String Function() text;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.text())));
    FcHaptics.selection();
    _reset?.cancel();
    setState(() {
      _reset = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _reset = null);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final copied = _reset != null;
    return Semantics(
      liveRegion: copied,
      child: FcIconButton(
        icon: copied ? FcIcon.check : FcIcon.copy,
        label: copied ? context.strings.copied : context.strings.copy,
        size: FcButtonSize.small,
        tint: quietTint(context.colors),
        onPressed: _copy,
      ),
    );
  }
}
