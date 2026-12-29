import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/services/linux_home.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// Offers to install Linux where a program needs it. Nothing once it is there.
class LinuxFirst extends ConsumerStatefulWidget {
  const LinuxFirst({super.key});

  @override
  ConsumerState<LinuxFirst> createState() => _LinuxFirstState();
}

class _LinuxFirstState extends ConsumerState<LinuxFirst>
    with Acting<LinuxFirst> {
  LinuxHome get _linux => ref.read(linuxProvider);

  /// The user has given up, which the installation reports as a failure.
  bool _isCancelled = false;

  void _install() {
    _isCancelled = false;
    unawaited(
      act(() async {
        try {
          await _linux.install();
        } on Exception {
          if (!_isCancelled) rethrow;
        }
      }),
    );
  }

  void _cancel() {
    _isCancelled = true;
    _linux.cancelInstall();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final state = ref.watch(linuxProvider).state.watch(context);
    if (state is LinuxReady) return const SizedBox.shrink();
    final text = switch (state) {
      LinuxUnsupported() => words.servicesLinuxCannot,
      LinuxBroken() => words.servicesLinuxBroken,
      _ => words.servicesLinuxText,
    };
    return Inset(
      top: FcSpace.x4,
      child: FcCard(
        tone: state is LinuxUnsupported ? FcTone.danger : FcTone.needsYou,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: WholeWords(
                words.servicesLinux,
                style: context.type.headline,
              ),
            ),
            const SizedBox(height: FcSpace.x1),
            WholeWords(text, style: context.type.callout),
            if (state case LinuxInstalling(:final done)) ...[
              const SizedBox(height: FcSpace.x3),
              WholeWords(
                words.phoneLinuxInstalling(words.percent(done)),
                style: context.type.callout,
              ),
              const SizedBox(height: FcSpace.x2),
              FcProgress(value: done, label: words.phoneLinuxInstall),
            ],
            if (state is! LinuxUnsupported) ...[
              const SizedBox(height: FcSpace.x3),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _button(words, state),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _button(Words words, LinuxState state) => switch (state) {
    LinuxInstalling() => FcButton(
      label: words.appCancel,
      kind: FcButtonKind.secondary,
      onPressed: _cancel,
    ),
    LinuxBroken() => FcButton(
      label: words.phoneLinuxAgain,
      busy: isBusy(),
      onPressed: _install,
    ),
    LinuxMissing(:final downloadBytes) when downloadBytes > 0 => Wrap(
      spacing: FcSpace.x3,
      runSpacing: FcSpace.x2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _start(words),
        WholeWords(
          words.phoneLinuxSize(words.bytes(downloadBytes)),
          style: context.type.footnote,
        ),
      ],
    ),
    _ => _start(words),
  };

  Widget _start(Words words) => FcButton(
    label: words.phoneLinuxInstall,
    icon: FcIcon.download,
    busy: isBusy(),
    onPressed: _install,
  );
}
