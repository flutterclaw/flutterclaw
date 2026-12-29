import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/transfer_run.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// What version 1 has left on this phone: a second copy of what is here, or,
/// while it [isWaiting], the only one there is.
class OldVersionSection extends ConsumerStatefulWidget {
  const OldVersionSection({
    required this.bytes,
    required this.isWaiting,
    required this.canDelete,
    required this.onChanged,
    this.hasWhatsAppLink = false,
    super.key,
  });

  final int bytes;

  /// It could not be brought over, and that can be tried again.
  final bool isWaiting;

  /// The keys of the old link of WhatsApp are part of it.
  final bool hasWhatsAppLink;

  /// Only agents that work show that nothing of it is needed any more.
  final bool canDelete;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<OldVersionSection> createState() => _OldVersionSectionState();
}

class _OldVersionSectionState extends ConsumerState<OldVersionSection>
    with Acting {
  late final Storage _storage = ref.read(thisPhoneProvider).storage;
  late final TransferRun _run = ref.read(transfersProvider).oldVersion;

  Future<void> _moveIn() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.settingsStorageOldMoveTitle,
      message: words.settingsStorageOldMoveText,
      confirm: words.settingsStorageReplace,
      destructive: true,
    );
    if (!sure) return;
    await _run.start(_storage.moveInOldVersion);
    if (mounted) await widget.onChanged();
  }

  Future<void> _delete() async {
    final words = context.words;
    final message = widget.isWaiting
        ? words.settingsStorageOldLoseText
        : words.settingsStorageOldText(words.bytes(widget.bytes));
    final sure = await showFcConfirm(
      context,
      title: words.settingsStorageOldTitle,
      message: widget.hasWhatsAppLink
          ? '$message\n\n${words.settingsStorageOldWhatsApp}'
          : message,
      confirm: words.settingsStorageOldDelete,
      destructive: true,
    );
    if (!sure || !mounted) return;
    var isAll = true;
    await act(() async {
      isAll = await _storage.deleteOldVersion();
      await widget.onChanged();
    });
    if (isAll || !mounted) return;
    await showFcAlert(
      context,
      title: words.settingsStorageOldSignInsTitle,
      message: words.settingsStorageOldSignIns,
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return ValueListenableBuilder(
      valueListenable: _run,
      builder: (context, state, _) {
        final isRunning = state is TransferRunning;
        return FcSection(
          footer: switch (_storage.oldVersionKeptUntil.watch(context)) {
            _ when widget.isWaiting => words.settingsStorageOldWaiting,
            final day? when day.isAfter(ref.read(nowProvider)()) =>
              words.settingsStorageOldKeep(When.of(context).within.day(day)),
            _ => words.settingsStorageOldNote,
          },
          children: [
            FcRow(
              icon: FcIcon.history,
              title: words.settingsStorageOld,
              value: words.bytes(widget.bytes),
              subtitle: switch (state) {
                TransferIdle() => null,
                TransferRunning(:final done) => words.settingsStorageOldMoving(
                  words.percent(done),
                ),
                TransferDone() => words.settingsStorageOldMoved,
                TransferFailed(:final trouble) => words.trouble(trouble),
              },
              subtitleTone: state is TransferFailed ? FcTone.danger : null,
            ),
            if (widget.isWaiting)
              FcButtonRow(
                label: words.settingsStorageOldMove,
                icon: FcIcon.download,
                busy: isRunning,
                onPressed: isBusy() ? null : () => unawaited(_moveIn()),
              ),
            if (widget.canDelete && !isRunning)
              FcButtonRow(
                label: words.settingsStorageOldDelete,
                icon: FcIcon.delete,
                destructive: true,
                busy: isBusy(),
                onPressed: () => unawaited(_delete()),
              ),
          ],
        );
      },
    );
  }
}
