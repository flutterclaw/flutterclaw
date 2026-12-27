import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/announce.dart';
import '../../../words/words.dart';
import 'trying.dart';

/// The last thing in a sheet, which saves what was entered in it. When that
/// fails, the reason stands above the button.
class SaveButton extends StatefulWidget {
  const SaveButton({required this.onSave, super.key});

  /// Throws when it cannot be saved. Null turns the button off.
  final Future<void> Function()? onSave;

  @override
  State<SaveButton> createState() => _SaveButtonState();
}

class _SaveButtonState extends State<SaveButton> with Trying {
  Future<void> _save() async {
    await tryTo(widget.onSave!);
    if (!mounted) return;
    if (trouble case final trouble?) {
      announceOnApple(context, context.words.trouble(trouble));
      _show();
    }
  }

  /// The button moves down when the reason appears, maybe out of sight. Nothing
  /// comes after it, so the end of the sheet shows both.
  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final motion = context.fc.motion;
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null) return;
    if (motion.reduced) return position.jumpTo(position.maxScrollExtent);
    unawaited(
      position.animateTo(
        position.maxScrollExtent,
        duration: motion.duration(FcMove.regular),
        curve: motion.curve,
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (trouble case final trouble?) ...[
          FcBanner(tone: FcTone.danger, text: words.trouble(trouble)),
          const SizedBox(height: FcSpace.x4),
        ],
        FcButton(
          label: words.appSave,
          size: FcButtonSize.large,
          expand: true,
          busy: isTrying,
          onPressed: widget.onSave == null ? null : _save,
        ),
      ],
    );
  }
}
