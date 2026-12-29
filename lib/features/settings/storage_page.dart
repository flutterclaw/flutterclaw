import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/full_phone.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/moved_in.dart';
import '../../app/parts/named_button.dart';
import '../../app/parts/owner.dart';
import '../../app/parts/restore_backup.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/transfer_run.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';
import 'backup_sheets.dart';
import 'damaged_copy_section.dart';
import 'old_version_section.dart';
import 'storage_bar.dart';

/// The trash is null while the agents of this phone do not work: they keep it.
typedef _Figures = ({StorageFacts facts, List<TrashItem>? trash});

/// Space, backup, deleted things.
class StoragePage extends ConsumerStatefulWidget {
  const StoragePage({super.key});

  @override
  ConsumerState<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<StoragePage> with Acting {
  late final Storage _storage = ref.read(thisPhoneProvider).storage;
  late final Transfers _transfers = ref.read(transfersProvider);

  Future<_Figures> _load() async {
    final facts = await _storage.facts();
    final isReady = ref.read(thisPhoneProvider).state.value is PhoneReady;
    return (facts: facts, trash: isReady ? await _storage.trash() : null);
  }

  Future<void> _backUp() async {
    final reason = context.words.appOwnerBackup;
    if (!await isOwner(context, ref, reason: reason) || !mounted) return;
    await showBackupSheet(
      context,
      storage: _storage,
      outside: ref.read(outsideProvider),
      run: _transfers.backup,
    );
    _transfers.backup.reset();
  }

  Future<void> _bringBack(Future<void> Function() reload) async {
    final reason = context.words.appOwnerRestore;
    if (!await isOwner(context, ref, reason: reason) || !mounted) return;
    await bringBackBackup(context, ref);
    if (mounted) await reload();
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

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider).state.watch(context);
    final isReady = phone is PhoneReady;
    return FcPage(
      title: words.settingsStorage,
      grouped: true,
      slivers: [
        const SliverToBoxAdapter(child: FullPhoneBanner()),
        // A phone that cannot start is mended here: with more space, or with a
        // backup.
        const SliverToBoxAdapter(child: PhoneObstacle()),
        Loaded.sliver(
          about: isReady,
          load: _load,
          builder: (context, figures, reload) => FcSliverGroup(
            slivers: [
              SliverToBoxAdapter(child: _Space(figures.facts)),
              SliverToBoxAdapter(child: _backupSection(phone, reload)),
              if (phone case PhoneReady(:final movedIn?))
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
              if (_storage.data.watch(context).damagedCopy case final copy?)
                SliverToBoxAdapter(child: DamagedCopySection(copy)),
              if (figures.trash case final trash?)
                _trash(context, trash, figures.facts.trash, reload),
              if (figures.facts.oldVersion case final bytes?
                  when isReady || figures.facts.isOldVersionWaiting)
                SliverToBoxAdapter(
                  child: OldVersionSection(
                    bytes: bytes,
                    isWaiting: figures.facts.isOldVersionWaiting,
                    hasWhatsAppLink: figures.facts.hasOldWhatsAppLink,
                    canDelete: isReady,
                    onChanged: reload,
                  ),
                ),
              const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _backupSection(PhoneState phone, Future<void> Function() reload) {
    final words = context.words;
    Widget row(
      TransferRun run, {
      required FcIcon icon,
      required String title,
      required String Function(String percent) running,
      required String done,
      required bool isPossible,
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
        // How far one is, and how it ended, can always be seen.
        enabled: isPossible || state is! TransferIdle,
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
          isPossible: phone is PhoneReady,
          onTap: _backUp,
        ),
        row(
          _transfers.restore,
          icon: FcIcon.download,
          title: words.settingsStorageBringBack,
          running: words.settingsStorageRestoring,
          done: words.settingsStorageRestoreDone,
          isPossible: phone is PhoneReady || phone is PhoneBroken,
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
            onRoutine: (routine) =>
                leaveFor(() => navigator.go(Destination.routines, [routine])),
          ),
        );
      },
    );
  }

  Widget _trash(
    BuildContext context,
    List<TrashItem> items,
    int bytes,
    Future<void> Function() reload,
  ) {
    final words = context.words;
    final when = When.of(context);
    if (items.isEmpty) {
      return SliverToBoxAdapter(
        child: FcSection(
          header: words.settingsStorageTrash,
          footer: words.settingsStorageTrashNote,
          children: [
            FcRow(icon: FcIcon.delete, title: words.settingsStorageTrashEmpty),
          ],
        ),
      );
    }
    return FcSliverSection(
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
            onPressed: () => unawaited(_emptyTrash(bytes, reload)),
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
          trailing: NamedButton(
            about: item.name,
            child: FcButton(
              label: words.settingsStorageRestore,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              busy: isBusy(item.id),
              onPressed: () => unawaited(_restoreItem(item, reload)),
            ),
          ),
        );
      },
    );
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
      (
        words.settingsStorageOld,
        facts.oldVersion ?? 0,
        color(AgentHue.orchid),
        null,
      ),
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
                    WholeWords(
                      words.bytes(facts.total),
                      style: context.type.largeTitle,
                    ),
                    WholeWords(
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
