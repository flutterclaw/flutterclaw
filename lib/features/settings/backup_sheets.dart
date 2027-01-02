import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/file_at.dart';
import '../../app/parts/transfer_parts.dart';
import '../../app/services/outside.dart';
import '../../app/state/transfer_run.dart';
import '../../local/this_phone.dart' show Storage;
import '../../words/words.dart';

/// The sheet in which a backup is made, watched and taken somewhere else.
Future<void> showBackupSheet(
  BuildContext context, {
  required Storage storage,
  required Outside outside,
  required TransferRun run,
}) => showFcSheet<void>(
  context,
  title: context.words.settingsStorageBackUp,
  initial: 0.75,
  builder: (context) => ValueListenableBuilder(
    valueListenable: run,
    builder: (context, state, _) => switch (state) {
      TransferIdle() => _BackupForm(
        onCreate: (password) =>
            run.start(() => storage.backUp(password: password)),
      ),
      TransferFailed(:final trouble) => _BackupForm(
        problem: context.words.trouble(trouble),
        onCreate: (password) =>
            run.start(() => storage.backUp(password: password)),
      ),
      TransferRunning(:final done) => TransferProgress(
        done: done,
        label: context.words.settingsStorageBackingUp(
          context.words.percent(done),
        ),
      ),
      TransferDone(:final path, :final hasDamagedChats) => _BackupReady(
        path: path,
        hasDamagedChats: hasDamagedChats,
        outside: outside,
      ),
    },
  ),
);

class _BackupForm extends StatefulWidget {
  const _BackupForm({required this.onCreate, this.problem});

  final ValueChanged<String?> onCreate;
  final String? problem;

  @override
  State<_BackupForm> createState() => _BackupFormState();
}

class _BackupFormState extends State<_BackupForm> {
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _showsMismatch = false;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _create() {
    final password = _password.text;
    if (password != _repeat.text && password.isNotEmpty) {
      setState(() => _showsMismatch = true);
      return;
    }
    widget.onCreate(password.isEmpty ? null : password);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return TransferBody(
      children: [
        TransferNote(words.settingsStorageBackUpNote),
        if (widget.problem case final problem?)
          FcBanner(tone: FcTone.danger, text: problem),
        FcTextField(
          controller: _password,
          label: words.settingsStoragePassword,
          help: words.settingsStoragePasswordNote,
          secret: true,
          onChanged: (_) => setState(() => _showsMismatch = false),
        ),
        if (_password.text.isNotEmpty)
          FcTextField(
            controller: _repeat,
            label: words.settingsStorageRepeatPassword,
            secret: true,
            error: _showsMismatch
                ? words.settingsStoragePasswordMismatch
                : null,
            onChanged: (_) => setState(() => _showsMismatch = false),
            onSubmitted: (_) => _create(),
          ),
        FcButton(
          label: words.settingsStorageCreate,
          size: FcButtonSize.large,
          expand: true,
          onPressed: _create,
        ),
      ],
    );
  }
}

class _BackupReady extends StatefulWidget {
  const _BackupReady({
    required this.path,
    required this.hasDamagedChats,
    required this.outside,
  });

  final String? path;
  final bool hasDamagedChats;
  final Outside outside;

  @override
  State<_BackupReady> createState() => _BackupReadyState();
}

class _BackupReadyState extends State<_BackupReady> with Acting {
  ChatFile _file() => fileAt(widget.path!);

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return TransferBody(
      children: [
        if (widget.hasDamagedChats)
          FcEmpty(
            icon: FcIcon.warning,
            title: words.settingsStorageBackupDamaged,
            text: words.settingsStorageBackupDamagedText,
          )
        else
          FcEmpty(
            icon: FcIcon.done,
            title: words.settingsStorageBackupReady,
            text: words.settingsStorageBackupKeep,
          ),
        if (widget.path != null) ...[
          Builder(
            builder: (button) => FcButton(
              label: words.settingsStorageShare,
              icon: FcIcon.share,
              size: FcButtonSize.large,
              expand: true,
              busy: isBusy('share'),
              onPressed: () => act(
                () => widget.outside.share(files: [_file()], from: button),
                key: 'share',
              ),
            ),
          ),
          FcButton(
            label: words.settingsStorageSave,
            kind: FcButtonKind.secondary,
            size: FcButtonSize.large,
            expand: true,
            busy: isBusy('save'),
            onPressed: () => act(() async {
              final saved = await widget.outside.save(_file());
              if (saved && context.mounted) {
                showFcNotice(context, words.settingsStorageSaved);
              }
            }, key: 'save'),
          ),
        ],
      ],
    );
  }
}
