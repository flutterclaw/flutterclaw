import 'dart:async';

import 'package:fc_client/fc_client.dart' show ChatFile, LocalFile, Trouble;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart' show BackupLock, Storage;
import '../../words/words.dart';
import '../services/app_services.dart';
import '../state/transfer_run.dart';
import 'attempt.dart';
import 'transfer_parts.dart';

/// Lets the user choose a backup and replaces everything with it. One that goes
/// on already, or has ended while nobody looked, is shown instead.
///
/// Completes when the sheet is closed and nothing runs any more, with whether
/// the backup is in place.
Future<bool> bringBackBackup(BuildContext context, WidgetRef ref) async {
  final storage = ref.read(thisPhoneProvider).storage;
  final transfers = ref.read(transfersProvider);
  final run = transfers.restore;
  if (run.value is TransferIdle) {
    if (transfers.isChoosing) return false;
    transfers.isChoosing = true;
    final file = await _chooseBackup(
      context,
      ref,
    ).whenComplete(() => transfers.isChoosing = false);
    if (file == null || !context.mounted) return false;
    transfers
      ..restored = file
      ..restoredIsLocked = await _isLocked(storage, file);
  }
  final file = transfers.restored;
  if (file == null || !context.mounted) return false;
  await _showRestoreSheet(
    context,
    storage: storage,
    file: file,
    isLocked: transfers.restoredIsLocked,
    run: run,
  );
  final isSeen = !run.isRunning;
  await run.ended;
  final end = run.value;
  if (isSeen) {
    run.reset();
  } else if (end is TransferFailed && context.mounted) {
    showFcNotice(context, context.words._whyNot(end.trouble));
  }
  return end is TransferDone;
}

extension on Words {
  String _whyNot(Trouble trouble) => switch (BackupLock.of(trouble)) {
    BackupLock.passwordMissing => settingsStorageNeedsPassword,
    BackupLock.passwordWrong => settingsStorageWrongPassword,
    null => this.trouble(trouble),
  };
}

/// A file that cannot be read is shown without a password; restoring it says what
/// is wrong with it.
Future<bool> _isLocked(Storage storage, LocalFile file) async {
  try {
    return await storage.needsPassword(file.path);
  } on Trouble {
    return false;
  }
}

Future<LocalFile?> _chooseBackup(BuildContext context, WidgetRef ref) async {
  final outside = ref.read(outsideProvider);
  var chosen = const <ChatFile>[];
  final worked = await attempt(
    context,
    () async => chosen = await outside.pickFiles(several: false),
  );
  if (!worked || chosen.isEmpty || !context.mounted) return null;
  if (chosen.first case final LocalFile file) return file;
  showFcNotice(context, context.words.settingsStorageUnreadable);
  return null;
}

/// The sheet in which the backup in [file] replaces what is on the phone.
Future<void> _showRestoreSheet(
  BuildContext context, {
  required Storage storage,
  required ChatFile file,
  required bool isLocked,
  required TransferRun run,
}) => showFcSheet<void>(
  context,
  title: context.words.settingsStorageBringBack,
  initial: 0.75,
  builder: (context) => ValueListenableBuilder(
    valueListenable: run,
    builder: (context, state, _) {
      final words = context.words;
      void start(String? password) => unawaited(
        run.start(
          () => storage.bringBack((file as LocalFile).path, password: password),
        ),
      );
      return switch (state) {
        TransferIdle() => _RestoreForm(
          file: file,
          isLocked: isLocked,
          onRestore: start,
        ),
        TransferFailed(:final trouble) => _RestoreForm(
          file: file,
          isLocked: isLocked,
          onRestore: start,
          problem: words._whyNot(trouble),
        ),
        TransferRunning(:final done) => TransferProgress(
          done: done,
          label: words.settingsStorageRestoring(words.percent(done)),
        ),
        TransferDone() => TransferBody(
          children: [
            FcEmpty(
              icon: FcIcon.done,
              title: words.settingsStorageRestoreDone,
              text: words.settingsStorageRestoreDoneText,
            ),
          ],
        ),
      };
    },
  ),
);

class _RestoreForm extends StatefulWidget {
  const _RestoreForm({
    required this.file,
    required this.isLocked,
    required this.onRestore,
    this.problem,
  });

  final ChatFile file;

  /// It opens only with a password.
  final bool isLocked;
  final ValueChanged<String?> onRestore;
  final String? problem;

  @override
  State<_RestoreForm> createState() => _RestoreFormState();
}

class _RestoreFormState extends State<_RestoreForm> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final size = widget.file.size;
    return TransferBody(
      children: [
        FcWell(
          child: Row(
            spacing: FcSpace.x3,
            children: [
              const FcIconView(FcIcon.document),
              Expanded(
                child: WholeWords(
                  widget.file.name,
                  style: context.type.headline,
                ),
              ),
              if (size != null)
                WholeWords(
                  words.bytes(size),
                  style: context.type.footnote.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        TransferNote(words.settingsStorageReplaces),
        TransferNote(words.settingsStorageOnlyYours),
        if (widget.problem case final problem?)
          FcBanner(tone: FcTone.danger, text: problem),
        if (widget.isLocked)
          FcTextField(
            controller: _password,
            label: words.settingsStorageRestorePassword,
            help: words.settingsStorageNeedsPassword,
            secret: true,
          ),
        ValueListenableBuilder(
          valueListenable: _password,
          builder: (context, password, _) => FcButton(
            label: words.settingsStorageReplace,
            size: FcButtonSize.large,
            expand: true,
            destructive: true,
            onPressed: widget.isLocked && password.text.isEmpty
                ? null
                : () =>
                      widget.onRestore(widget.isLocked ? password.text : null),
          ),
        ),
      ],
    );
  }
}
