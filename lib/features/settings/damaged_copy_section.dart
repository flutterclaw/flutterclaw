import 'dart:async';
import 'dart:io';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/file_at.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// The chats that could not be read and were set aside, for as long as their
/// file is there.
class DamagedCopySection extends ConsumerStatefulWidget {
  const DamagedCopySection(this.copy, {super.key});

  final DamagedCopy copy;

  @override
  ConsumerState<DamagedCopySection> createState() => _DamagedCopyState();
}

class _DamagedCopyState extends ConsumerState<DamagedCopySection> with Acting {
  /// The newest messages may be in the log next to it.
  List<String> get _paths => [
    for (final path in [widget.copy.path, '${widget.copy.path}-wal'])
      if (File(path).existsSync()) path,
  ];

  Future<void> _share(BuildContext button) async {
    final words = context.words;
    // Unlike a backup with a password, everybody can read it.
    final sure = await showFcConfirm(
      context,
      title: words.settingsStorageDamagedShareTitle,
      message: words.settingsStorageDamagedShareText,
      confirm: words.settingsStorageShare,
    );
    if (!sure || !button.mounted) return;
    await act(
      () => ref
          .read(outsideProvider)
          .share(
            files: [for (final path in _paths) fileAt(path)],
            from: button,
          ),
      key: 'share',
    );
  }

  Future<void> _delete() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.settingsStorageDamagedDeleteTitle,
      message: words.settingsStorageDamagedDeleteText,
      confirm: words.appDelete,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await act(
      () => ref.read(thisPhoneProvider).storage.deleteDamagedCopy(),
      key: 'delete',
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcSection(
      header: words.settingsStorageDamaged,
      footer: words.settingsStorageDamagedText,
      children: [
        FcRow(
          icon: FcIcon.document,
          title: words.settingsStorageDamagedFile,
          value: When.of(context).day(widget.copy.at),
        ),
        Builder(
          builder: (button) => FcButtonRow(
            label: words.settingsStorageShare,
            busy: isBusy('share'),
            onPressed: () => unawaited(_share(button)),
          ),
        ),
        FcButtonRow(
          label: words.settingsStorageDamagedDelete,
          destructive: true,
          busy: isBusy('delete'),
          onPressed: () => unawaited(_delete()),
        ),
      ],
    );
  }
}
