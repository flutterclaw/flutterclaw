import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show ChatFile, LocalFile, TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/outside.dart';
import '../../local/this_phone.dart' show Storage;
import '../../words/words.dart';
import 'transfer_run.dart';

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
      TransferRunning(:final done) => _Progress(
        done: done,
        label: context.words.settingsStorageBackingUp(
          context.words.percent(done),
        ),
      ),
      TransferDone(:final path) => _BackupReady(path: path, outside: outside),
    },
  ),
);

/// The sheet in which the backup in [file] replaces what is on the phone.
Future<void> showRestoreSheet(
  BuildContext context, {
  required Storage storage,
  required ChatFile file,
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
        TransferIdle() => _RestoreForm(file: file, onRestore: start),
        TransferFailed(:final trouble) => _RestoreForm(
          file: file,
          onRestore: start,
          problem: trouble.kind == TroubleKind.rejected
              ? words.settingsStorageWrongPassword
              : words.trouble(trouble),
        ),
        TransferRunning(:final done) => _Progress(
          done: done,
          label: words.settingsStorageRestoring(words.percent(done)),
        ),
        TransferDone() => _Body(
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

class _Body extends StatelessWidget {
  const _Body({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      FcWidth.of(context).margin,
      FcSpace.x2,
      FcWidth.of(context).margin,
      FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x4,
      children: children,
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.type.callout.copyWith(color: context.colors.textSecondary),
  );
}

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
    return _Body(
      children: [
        _Note(words.settingsStorageBackUpNote),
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

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.label});

  final double done;
  final String label;

  @override
  Widget build(BuildContext context) => _Body(
    children: [
      const SizedBox(height: FcSpace.x4),
      Text(label, style: context.type.headline, textAlign: TextAlign.center),
      FcProgress(value: done, label: label),
      const SizedBox(height: FcSpace.x8),
    ],
  );
}

class _BackupReady extends StatefulWidget {
  const _BackupReady({required this.path, required this.outside});

  final String? path;
  final Outside outside;

  @override
  State<_BackupReady> createState() => _BackupReadyState();
}

class _BackupReadyState extends State<_BackupReady> with Acting {
  ChatFile _file() {
    final path = widget.path!;
    final stat = File(path).statSync();
    return LocalFile(
      id: path,
      name: path.split('/').last,
      mimeType: 'application/octet-stream',
      path: path,
      size: stat.size < 0 ? 0 : stat.size,
      read: (path) => File(path).openRead(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return _Body(
      children: [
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

class _RestoreForm extends StatefulWidget {
  const _RestoreForm({
    required this.file,
    required this.onRestore,
    this.problem,
  });

  final ChatFile file;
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
    return _Body(
      children: [
        FcWell(
          child: Row(
            spacing: FcSpace.x3,
            children: [
              const FcIconView(FcIcon.document),
              Expanded(
                child: Text(widget.file.name, style: context.type.headline),
              ),
              if (size != null)
                Text(
                  words.bytes(size),
                  style: context.type.footnote.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        _Note(words.settingsStorageReplaces),
        if (widget.problem case final problem?)
          FcBanner(tone: FcTone.danger, text: problem),
        FcTextField(
          controller: _password,
          label: words.settingsStorageRestorePassword,
          secret: true,
        ),
        FcButton(
          label: words.settingsStorageReplace,
          size: FcButtonSize.large,
          expand: true,
          destructive: true,
          onPressed: () =>
              widget.onRestore(_password.text.isEmpty ? null : _password.text),
        ),
      ],
    );
  }
}
