import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/services/linux_home.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// The Linux environment in which agents run commands.
class LinuxPage extends ConsumerStatefulWidget {
  const LinuxPage({super.key});

  @override
  ConsumerState<LinuxPage> createState() => _LinuxPageState();
}

class _LinuxPageState extends ConsumerState<LinuxPage> with Acting<LinuxPage> {
  LinuxHome get _linux => ref.read(linuxProvider);

  /// The user has given up, which the installation reports as a failure.
  bool _isCancelled = false;

  Future<void> _install() {
    _isCancelled = false;
    return act(() async {
      try {
        await _linux.install();
      } on Exception {
        if (!_isCancelled) rethrow;
      }
    });
  }

  void _cancel() {
    _isCancelled = true;
    _linux.cancelInstall();
  }

  Future<void> _remove() async {
    final words = context.words;
    final isSure = await showFcConfirm(
      context,
      title: words.phoneLinuxRemoveAsk,
      message: words.phoneLinuxRemoveWhy,
      confirm: words.appRemove,
      destructive: true,
    );
    if (isSure && mounted) await act(key: 'remove', _linux.remove);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final state = ref.watch(linuxProvider).state.watch(context);
    final isAndroid = ref.watch(factsProvider).isAndroid;
    if (state is LinuxUnsupported || !isAndroid) {
      final (title, text) = switch (state) {
        _ when !isAndroid => (
          words.phoneLinuxNotHere,
          words.phoneLinuxNotHereWhy,
        ),
        LinuxUnsupported(isLeftOut: true) => (
          words.phoneLinuxLeftOut,
          words.phoneLinuxLeftOutWhy,
        ),
        _ => (words.phoneLinuxCannot, words.phoneLinuxCannotWhy),
      };
      return FcPage(
        title: words.phoneLinux,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: FcEmpty(
              icon: FcIcon.terminal,
              title: title,
              text: text,
              action: words.linkAddMachine,
              onAction: () => context.cover(const AddMachineCover()),
            ),
          ),
        ],
      );
    }
    return FcPage(
      title: words.phoneLinux,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            icon: FcIcon.terminal,
            title: words.phoneLinuxTitle,
            subtitle: words.phoneLinuxWhat,
            state: switch (state) {
              LinuxReady(:final version) => version,
              LinuxBroken() => words.phoneLinuxBroken,
              _ => null,
            },
            tone: state is LinuxReady ? FcTone.success : FcTone.danger,
          ),
        ),
        SliverToBoxAdapter(
          child: Inset(top: FcSpace.x5, child: _action(words, state)),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.phoneLinuxFor,
            footer: words.phoneLinuxSafe,
            children: [
              FcRow(icon: FcIcon.code, title: words.phoneLinuxForCode),
              FcRow(icon: FcIcon.files, title: words.phoneLinuxForFiles),
              FcRow(icon: FcIcon.tool, title: words.phoneLinuxForTools),
            ],
          ),
        ),
        if (state case LinuxReady() || LinuxBroken())
          SliverToBoxAdapter(
            child: FcSection(
              footer: words.phoneLinuxFilesStay,
              children: [
                if (state case LinuxReady(:final bytes?))
                  FcRow(
                    title: words.phoneLinuxSpace,
                    value: words.bytes(bytes),
                  ),
                FcButtonRow(
                  label: words.phoneLinuxRemove,
                  icon: FcIcon.delete,
                  destructive: true,
                  busy: isBusy('remove'),
                  onPressed: () => unawaited(_remove()),
                ),
              ],
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
      ],
    );
  }

  Widget _action(Words words, LinuxState state) => switch (state) {
    LinuxMissing(:final downloadBytes) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcButton(
          label: words.phoneLinuxInstall,
          icon: FcIcon.download,
          size: FcButtonSize.large,
          expand: true,
          busy: isBusy(),
          onPressed: _install,
        ),
        // Not known in the first moment.
        if (downloadBytes > 0) ...[
          const SizedBox(height: FcSpace.x2),
          WholeWords(
            words.phoneLinuxSize(words.bytes(downloadBytes)),
            textAlign: TextAlign.center,
            style: context.type.footnote.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ],
      ],
    ),
    LinuxInstalling(:final done) => FcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WholeWords(
            words.phoneLinuxInstalling(words.percent(done)),
            style: context.type.headline.copyWith(color: context.colors.text),
          ),
          const SizedBox(height: FcSpace.x3),
          FcProgress(value: done, label: words.phoneLinuxInstall),
          const SizedBox(height: FcSpace.x3),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FcButton(
              label: words.appCancel,
              kind: FcButtonKind.secondary,
              onPressed: _cancel,
            ),
          ),
        ],
      ),
    ),
    LinuxBroken(:final detail) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcBanner(
          tone: FcTone.danger,
          text: words.phoneLinuxBrokenWhy,
          action: isBusy() ? words.phoneStarting : words.phoneLinuxAgain,
          onAction: isBusy() ? null : _install,
        ),
        const SizedBox(height: FcSpace.x2),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
          child: WholeWords(
            words.machinesDetail(detail),
            style: context.type.footnote.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
      ],
    ),
    LinuxReady() || LinuxUnsupported() => const SizedBox.shrink(),
  };
}
