import 'dart:async';

import 'package:fc_client/fc_client.dart' show ChatFile, LocalFile;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/moved_in.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'backup_sheets.dart';
import 'storage_bar.dart';
import 'transfer_run.dart';

typedef _Figures = ({StorageFacts facts, List<TrashItem> trash});

/// Space, backup, deleted things.
class StoragePage extends ConsumerStatefulWidget {
  const StoragePage({super.key});

  @override
  ConsumerState<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<StoragePage> with Acting {
  late final Storage _storage = ref.read(thisPhoneProvider).storage;
  late final Transfers _transfers = ref.read(transfersProvider);

  Future<_Figures> _load() async =>
      (facts: await _storage.facts(), trash: await _storage.trash());

  Future<void> _backUp() async {
    await showBackupSheet(
      context,
      storage: _storage,
      outside: ref.read(outsideProvider),
      run: _transfers.backup,
    );
    _transfers.backup.reset();
  }

  /// Shows the restore that goes on or has ended, or begins one.
  Future<void> _bringBack(Future<void> Function() reload) async {
    final run = _transfers.restore;
    if (run.value is TransferIdle && !await _chooseBackup()) return;
    final file = _transfers.restored;
    if (file == null || !mounted) return;
    await showRestoreSheet(context, storage: _storage, file: file, run: run);
    run.reset();
    if (mounted) await reload();
  }

  Future<bool> _chooseBackup() async {
    final outside = ref.read(outsideProvider);
    var chosen = const <ChatFile>[];
    if (!await attempt(
      context,
      () async => chosen = await outside.pickFiles(several: false),
    )) {
      return false;
    }
    if (chosen.isEmpty || !mounted) return false;
    final file = chosen.first;
    if (file is! LocalFile) {
      showFcNotice(context, context.words.settingsStorageUnreadable);
      return false;
    }
    _transfers.restored = file;
    return true;
  }

  Future<void> _restoreItem(TrashItem item, Future<void> Function() reload) {
    final done = context.words.settingsStorageRestored(item.name);
    return act(
      () async {
        await _storage.restore(item.id);
        await reload();
      },
      key: item.id,
      done: done,
    );
  }

  Future<void> _emptyTrash(int bytes, Future<void> Function() reload) async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.settingsStorageEmptyTrashTitle,
      message: words.settingsStorageEmptyTrashText(words.bytes(bytes)),
      confirm: words.settingsStorageEmptyTrash,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await act(() async {
      await _storage.emptyTrash();
      await reload();
    }, key: 'empty');
  }

  Future<void> _deleteOld(int bytes, Future<void> Function() reload) async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.settingsStorageOldTitle,
      message: words.settingsStorageOldText(words.bytes(bytes)),
      confirm: words.settingsStorageOldDelete,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await act(() async {
      await _storage.deleteOldVersion();
      await reload();
    }, key: 'old');
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcPage(
      title: words.settingsStorage,
      grouped: true,
      slivers: [
        Loaded.sliver(
          load: _load,
          builder: (context, figures, reload) => SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: _Space(figures.facts)),
              SliverToBoxAdapter(child: _backupSection(context, reload)),
              if (ref.watch(thisPhoneProvider).state.watch(context)
                  case PhoneReady(:final movedIn?))
                SliverToBoxAdapter(
                  child: FcSection(
                    children: [
                      FcRow(
                        icon: FcIcon.history,
                        title: words.settingsStorageMoved,
                        onTap: () => unawaited(_showMoved(movedIn)),
                      ),
                    ],
                  ),
                ),
              ..._trash(context, figures, reload),
              if (figures.facts.oldVersion case final bytes?)
                SliverToBoxAdapter(
                  child: FcSection(
                    footer: words.settingsStorageOldNote,
                    children: [
                      FcRow(
                        icon: FcIcon.history,
                        title: words.settingsStorageOld,
                        value: words.bytes(bytes),
                      ),
                      FcButtonRow(
                        label: words.settingsStorageOldDelete,
                        destructive: true,
                        busy: isBusy('old'),
                        onPressed: () => unawaited(_deleteOld(bytes, reload)),
                      ),
                    ],
                  ),
                ),
              const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _backupSection(BuildContext context, Future<void> Function() reload) {
    final words = context.words;
    Widget row(
      TransferRun run, {
      required FcIcon icon,
      required String title,
      required String Function(String percent) running,
      required String done,
      required VoidCallback onTap,
    }) => ValueListenableBuilder(
      valueListenable: run,
      builder: (context, state, _) => FcRow(
        icon: icon,
        title: title,
        subtitle: switch (state) {
          TransferIdle() => null,
          TransferRunning(done: final part) => running(words.percent(part)),
          TransferDone() => done,
          TransferFailed(:final trouble) => words.trouble(trouble),
        },
        subtitleTone: state is TransferFailed ? FcTone.danger : null,
        onTap: onTap,
      ),
    );
    return FcSection(
      footer: words.settingsStorageBackUpNote,
      children: [
        row(
          _transfers.backup,
          icon: FcIcon.upload,
          title: words.settingsStorageBackUp,
          running: words.settingsStorageBackingUp,
          done: words.settingsStorageBackupReady,
          onTap: _backUp,
        ),
        row(
          _transfers.restore,
          icon: FcIcon.download,
          title: words.settingsStorageBringBack,
          running: words.settingsStorageRestoring,
          done: words.settingsStorageRestoreDone,
          onTap: () => unawaited(_bringBack(reload)),
        ),
      ],
    );
  }

  /// What came from version 1, for those who have closed it too early.
  Future<void> _showMoved(MigrationReport report) {
    final navigator = AppNavigator.of(context);
    return showFcSheet<void>(
      context,
      title: context.words.settingsStorageMoved,
      initial: 0.75,
      builder: (context) {
        void leaveFor(void Function() open) {
          Navigator.pop(context);
          open();
        }

        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            FcWidth.of(context).margin,
            0,
            FcWidth.of(context).margin,
            FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
          ),
          child: MovedInView(
            report,
            onAddAccount: (id) =>
                leaveFor(() => navigator.cover(AddAccountCover(id))),
            onSettings: (trail) =>
                leaveFor(() => navigator.cover(SettingsCover(trail))),
          ),
        );
      },
    );
  }

  List<Widget> _trash(
    BuildContext context,
    _Figures figures,
    Future<void> Function() reload,
  ) {
    final words = context.words;
    final when = When.of(context);
    final items = figures.trash;
    if (items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsStorageTrash,
            footer: words.settingsStorageTrashNote,
            children: [
              FcRow(
                icon: FcIcon.delete,
                title: words.settingsStorageTrashEmpty,
              ),
            ],
          ),
        ),
      ];
    }
    return [
      FcSliverSection(
        header: words.settingsStorageTrash,
        footer: words.settingsStorageTrashNote,
        itemCount: items.length + 1,
        itemBuilder: (context, index) {
          if (index == items.length) {
            return FcButtonRow(
              label: words.settingsStorageEmptyTrash,
              icon: FcIcon.delete,
              destructive: true,
              busy: isBusy('empty'),
              onPressed: () =>
                  unawaited(_emptyTrash(figures.facts.trash, reload)),
            );
          }
          final item = items[index];
          final kind = switch (item.kind) {
            TrashKind.agent => (FcIcon.agents, words.settingsStorageKindAgent),
            TrashKind.skill => (FcIcon.skill, words.settingsStorageKindSkill),
            TrashKind.file => (FcIcon.files, words.settingsStorageKindFile),
          };
          return FcRow(
            key: ValueKey(item.id),
            icon: kind.$1,
            title: item.name,
            subtitle: words.settingsStorageDeletedOn(
              kind.$2,
              when.date(item.deletedAt),
              when.date(item.goneAt),
            ),
            trailing: FcButton(
              label: words.settingsStorageRestore,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              busy: isBusy(item.id),
              onPressed: () => unawaited(_restoreItem(item, reload)),
            ),
          );
        },
      ),
    ];
  }
}

/// How much there is, and of what.
class _Space extends StatelessWidget {
  const _Space(this.facts);

  final StorageFacts facts;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final brightness = context.colors.brightness;
    Color color(AgentHue hue) => hue.colors(brightness).solid;
    final parts = [
      (words.settingsStorageChats, facts.chats, color(AgentHue.wing), null),
      (
        words.settingsStorageFiles,
        facts.files,
        color(AgentHue.tangerine),
        null,
      ),
      (words.settingsStorageMedia, facts.media, color(AgentHue.cobalt), null),
      (
        words.settingsStorageLinux,
        facts.linux,
        color(AgentHue.lime),
        const LinuxSpot(),
      ),
      (words.settingsStorageTrash, facts.trash, color(AgentHue.graphite), null),
    ];
    return FcSection(
      children: [
        FcRowSurface(
          padding: const EdgeInsets.all(FcSpace.x4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      words.bytes(facts.total),
                      style: context.type.largeTitle,
                    ),
                    Text(
                      words.settingsStorageTotal,
                      style: context.type.callout.copyWith(
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              StorageBar(
                parts: [
                  for (final (_, bytes, color, _) in parts)
                    (bytes: bytes, color: color),
                ],
              ),
            ],
          ),
        ),
        for (final (title, bytes, color, spot) in parts)
          if (bytes > 0)
            FcRow(
              leading: StorageSwatch(color),
              title: title,
              value: words.bytes(bytes),
              onTap: spot == null ? null : () => context.open(spot),
            ),
      ],
    );
  }
}
