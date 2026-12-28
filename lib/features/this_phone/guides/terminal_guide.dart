import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/owner.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../reach.dart';
import 'guide_frame.dart';

/// The terminal interface of Hermes, with one line that has everything in it.
class TerminalGuide extends ConsumerStatefulWidget {
  const TerminalGuide({super.key});

  @override
  ConsumerState<TerminalGuide> createState() => _TerminalGuideState();
}

class _TerminalGuideState extends ConsumerState<TerminalGuide>
    with Acting<TerminalGuide> {
  bool _isWindows = false;
  AccessKey? _key;

  Future<void> _make() async {
    // A second tap may come before the page has changed.
    if (_key != null) return;
    final label = context.words.phoneTerminalLabel;
    final reason = context.words.appOwnerKey;
    final connections = ref.read(thisPhoneProvider).connections;
    await act(() async {
      if (!await isOwner(context, ref, reason: reason)) return;
      final key = await connections.createKey(label);
      if (mounted) setState(() => _key = key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final key = _key;
    final address = addressIn(context, ref, GatewayPort.hermes);
    return Steps([
      StepItem(
        words.phoneTerminalSystem,
        FcChoice<bool>(
          label: words.phoneTerminalSystem,
          options: {false: words.phoneMacLinux, true: words.phoneWindows},
          value: _isWindows,
          onChanged: (value) => setState(() => _isWindows = value),
        ),
      ),
      if (key == null)
        StepItem(
          words.phoneTerminalKey,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: FcSpace.x3,
            children: [
              WholeWords(
                words.phoneTerminalMay,
                style: context.type.callout.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
              FcButton(
                label: words.phoneMakeCommand,
                busy: isBusy(),
                onPressed: _make,
              ),
            ],
          ),
        )
      else ...[
        StepItem(
          _isWindows
              ? words.phoneTerminalPasteWindows
              : words.phoneTerminalPaste,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              CopyLine(
                terminalCommand(address, key.key, isWindows: _isWindows),
                isSecret: true,
              ),
              const OnlyOnce(),
            ],
          ),
        ),
      ],
    ]);
  }
}
