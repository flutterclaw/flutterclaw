import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/changes.dart';
import 'parts/known_agent.dart';
import 'parts/memory_editor.dart';
import 'parts/memory_sheet.dart';
import 'parts/revisions.dart';
import 'parts/set_turned_off.dart';

/// What an agent remembers.
class MemoryPage extends StatelessWidget {
  const MemoryPage({required this.machineId, required this.agentId, super.key});

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _MemoryView(own),
  );
}

typedef _All = ({Memories about, Memories notes, bool isOff});

class _MemoryView extends ConsumerStatefulWidget {
  const _MemoryView(this.own);

  final OwnAgent own;

  @override
  ConsumerState<_MemoryView> createState() => _MemoryViewState();
}

class _MemoryViewState extends ConsumerState<_MemoryView> with Acting {
  static const String _toolset = 'memory';

  late final _editor = MemoryEditor(widget.own.home, widget.own.profile.id);

  /// Whether something is there. While nothing is, the button in the middle of
  /// the page is enough.
  bool _hasEntries = false;

  Future<_All> _load() async {
    final all = (
      about: await _editor.read(AgentDocument.user),
      notes: await _editor.read(AgentDocument.memory),
      isOff: await widget.own.home.isTurnedOff(widget.own.profile.id, _toolset),
    );
    if (mounted) setState(() => _hasEntries = !_isEmpty(all));
    return all;
  }

  static bool _isEmpty(_All all) =>
      all.about.entries.isEmpty && all.notes.entries.isEmpty;

  Future<void> _write(AgentDocument document, [String? entry]) {
    final revisions = ref.read(agentRevisions);
    return showMemorySheet(
      context,
      editor: _editor,
      document: document,
      name: widget.own.profile.name,
      entry: entry,
      onTried: () => revisions.touch(widget.own.profile.id),
      onForget: entry == null ? null : () => _remove(document, entry),
    );
  }

  Future<void> _remove(AgentDocument document, String entry) async {
    final words = context.words;
    final last = lastingContext(context);
    final revisions = ref.read(agentRevisions);
    final agentId = widget.own.profile.id;
    var index = 0;
    final isDone = await act(
      () async => index = await _editor.remove(document, entry),
    );
    // Also after a failure: the agent may have been faster.
    revisions.touch(agentId);
    if (!isDone || !mounted) return;
    showFcNotice(
      context,
      words.agentsForgotten,
      icon: FcIcon.delete,
      action: words.appUndo,
      // The page may be closed by then.
      onAction: () async {
        await attempt(last, () => _editor.putBack(document, entry, index));
        revisions.touch(agentId);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final AgentProfile(:id, :name, :disabledToolsets) = widget.own.profile;
    final revisions = ref.watch(agentRevisions);
    final settings = ref.watch(thisPhoneProvider).settings;
    final hash = settings.all.watch(context).hash;
    // Somebody can turn off that the agents read them.
    final readsAbout = settings['memory.user_profile_enabled'] != false;
    final readsNotes = settings['memory.memory_enabled'] != false;
    return FcPage(
      title: words.agentsMemory,
      grouped: true,
      primaryAction: _hasEntries
          ? FcBarItem(
              id: 'remember',
              label: words.agentsRemember,
              icon: FcIcon.add,
              onPressed: () => _write(AgentDocument.user),
            )
          : null,
      slivers: [
        ListenableBuilder(
          listenable: revisions,
          builder: (context, _) => Loaded<_All>.sliver(
            load: _load,
            about: (revisions.of(id), disabledToolsets, hash),
            waiting: const FcSkeleton.rows(6, leading: false),
            builder: (context, all, _) {
              if (_isEmpty(all)) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: FcEmpty(
                    icon: FcIcon.memory,
                    title: words.agentsMemoryNone(name),
                    text: all.isOff
                        ? words.agentsMemoryOff(name)
                        : words.agentsMemoryNoneMore,
                    action: words.agentsRemember,
                    onAction: () => _write(AgentDocument.user),
                  ),
                );
              }
              return FcSliverGroup(
                slivers: [
                  if (all.isOff)
                    SliverToBoxAdapter(
                      child: TurnedOffRow(
                        own: widget.own,
                        toolset: _toolset,
                        text: words.agentsMemoryOff(name),
                      ),
                    ),
                  _Entries(
                    header: words.agentsMemoryAbout,
                    footer: readsAbout ? null : words.agentsMemoryUnread(name),
                    memories: all.about,
                    onOpen: (entry) => _write(AgentDocument.user, entry),
                    onRemove: (entry) => _remove(AgentDocument.user, entry),
                    onAdd: () => _write(AgentDocument.user),
                  ),
                  _Entries(
                    header: words.agentsMemoryNotes,
                    footer: readsNotes ? null : words.agentsMemoryUnread(name),
                    memories: all.notes,
                    onOpen: (entry) => _write(AgentDocument.memory, entry),
                    onRemove: (entry) => _remove(AgentDocument.memory, entry),
                    onAdd: () => _write(AgentDocument.memory),
                  ),
                  SliverToBoxAdapter(
                    child: FcSection(
                      header: words.agentsMemoryRoom,
                      footer: all.isOff || !readsAbout || !readsNotes
                          ? null
                          : words.agentsMemoryMore(name),
                      children: [_Room(all)],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Entries extends StatelessWidget {
  const _Entries({
    required this.header,
    required this.footer,
    required this.memories,
    required this.onOpen,
    required this.onRemove,
    required this.onAdd,
  });

  final String header;
  final String? footer;
  final Memories memories;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onRemove;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final entries = memories.entries;
    if (entries.isEmpty) {
      return SliverToBoxAdapter(
        child: FcSection(
          header: header,
          footer: footer,
          children: [
            FcButtonRow(
              label: words.appAdd,
              icon: FcIcon.add,
              onPressed: onAdd,
            ),
          ],
        ),
      );
    }
    return FcSliverSection(
      header: header,
      footer: footer,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final actions = [
          FcAction(
            label: words.agentsForget,
            icon: FcIcon.delete,
            destructive: true,
            onSelected: () => onRemove(entry),
          ),
        ];
        return FcSwipe(
          key: ValueKey(entry),
          trailing: actions,
          child: FcRow(
            title: entry,
            disclosure: false,
            onTap: () => onOpen(entry),
          ),
        );
      },
    );
  }
}

/// How much of what it may remember is used up.
class _Room extends StatelessWidget {
  const _Room(this.all);

  final _All all;

  static double _share(Memories memories) =>
      memories.limit == 0 ? 0 : memories.size / memories.limit;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    Widget bar(String name, Memories memories) {
      final share = _share(memories);
      final isFull = share > 0.9;
      final color = isFull ? context.colors.tone(FcTone.danger) : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: FcSpace.x3,
            children: [
              WholeWords(name, style: context.type.callout),
              WholeWords(
                isFull
                    ? words.agentsMemoryFull(words.percent(share))
                    : words.percent(share),
                style: context.type.callout.copyWith(
                  color: color?.ink ?? context.colors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: FcSpace.x2),
          ExcludeSemantics(
            child: FcProgress(value: share.clamp(0, 1), color: color?.solid),
          ),
        ],
      );
    }

    return FcRowSurface(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x2),
        child: Column(
          children: [
            bar(words.agentsMemoryAbout, all.about),
            const SizedBox(height: FcSpace.x4),
            bar(words.agentsMemoryNotes, all.notes),
          ],
        ),
      ),
    );
  }
}
