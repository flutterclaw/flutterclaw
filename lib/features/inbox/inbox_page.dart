import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show ChatFeed, ChatFilter, Machine, Routine, Trouble;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/needs_you.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/link_line.dart';
import '../../app/parts/moved_in.dart';
import '../../app/parts/plain_list.dart';
import '../../app/parts/timely.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart'
    show MediaTask, MigrationReport, PhoneReady;
import '../../words/words.dart';
import 'need_row.dart';
import 'needs_view.dart';
import 'update_row.dart';
import 'updates.dart';

/// What waits for the user, and what happened in the meantime.
class InboxPage extends ConsumerStatefulWidget {
  const InboxPage({super.key});

  @override
  ConsumerState<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends ConsumerState<InboxPage> {
  late final UpdateMemory _memory = UpdateMemory(ref.read(preferencesProvider));

  /// What was new when it came on the screen. It stays marked until the user goes
  /// somewhere else.
  final Set<String> _new = {};
  bool _isShown = false;

  /// What was there when the page was last seen. Nothing is followed while it is
  /// hidden.
  List<Update> _updates = const [];

  /// The chats that were active last. One whose last turn has just failed is
  /// among them. Null while the page is hidden.
  ChatFeed? _chats;

  /// The requests on the screen. Null before it is seen.
  Set<String>? _known;

  /// Whether a request came while the user was here. TalkBack then reads the
  /// line that says how many wait.
  bool _hasNews = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isShown = TickerMode.valuesOf(context).enabled;
    if (_isShown && !isShown) {
      _new.clear();
      _known = null;
      _hasNews = false;
      _chats?.close();
      _chats = null;
    }
    if (isShown) {
      _chats ??= ref.read(fleetProvider).chats(const ChatFilter());
    }
    _isShown = isShown;
  }

  @override
  void dispose() {
    _chats?.close();
    super.dispose();
  }

  /// Reads what comes while the user is here, and leaves the focus alone.
  void _announce(List<Need> needs) {
    if (!_isShown) return;
    final known = _known;
    _known = {for (final need in needs) need.id};
    if (known == null) return;
    final came = [
      for (final need in needs)
        if (!known.contains(need.id)) needTitle(context, ref, need),
    ];
    if (came.isEmpty) return;
    _hasNews = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) announceOnApple(context, came.join('\n'));
    });
  }

  void _see(List<Update> updates) {
    if (!_isShown) return;
    _new.addAll(_memory.unseen(updates));
    // Others may listen, and this is the middle of a frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isShown) _memory.see(updates);
    });
  }

  List<Update> _watchUpdates(BuildContext context) {
    if (!_isShown) return _updates;
    final phone = ref.watch(thisPhoneProvider);
    final machines = ref.watch(fleetProvider).machines.watch(context);
    return _updates = collectUpdates(
      now: ref.watch(nowProvider)(),
      machines: [
        for (final machine in machines)
          (
            machine: machine,
            link: machine.link.watch(context),
            warning: machine.info.watch(context).warning,
          ),
      ],
      routines: [
        for (final machine in machines)
          if (machine.routines case final routines?)
            ...routines.all.watch(context),
      ],
      channels: phone.channels.all.watch(context),
      helpers: phone.connections.helpers.watch(context),
      accounts: phone.accounts.all.watch(context),
      chats: [
        for (final chat in _chats!.state.watch(context).chats)
          if (chat.failedAt case final failedAt?)
            ChatUpdate(chat, failedAt: failedAt),
      ],
      hasMissedVoice:
          ref.watch(preferencesProvider).hasMissedVoice.watch(context) &&
          phone.mediaWork.of(MediaTask.transcribe).watch(context).isByPhone,
      oldVersionKeptUntil: phone.storage.oldVersionKeptUntil.watch(context),
      moreMoved: switch (phone.state.watch(context)) {
        // It is over once all that there was to say is put right.
        PhoneReady(movedIn: MigrationReport(:final later?))
            when movedInShort(context, ref, later) != null =>
          later,
        _ => null,
      },
      oldWhatsApp: phone.channels.oldWhatsApp.watch(context),
    );
  }

  Future<void> _refresh() => attempt(context, () async {
    Trouble? trouble;
    // One that fails must not hide the news of the others.
    Future<void> ask(Machine machine) async {
      try {
        await machine.routines?.refresh();
      } on Exception catch (error, trace) {
        // The page says already which ones are not connected.
        if (machine.link.value.isUp) trouble ??= troubleOf(error, trace);
      }
    }

    await Future.wait(ref.read(fleetProvider).machines.value.map(ask));
    if (trouble case final trouble?) throw trouble;
  });

  void _clear(List<Update> updates, List<Update> all) {
    final words = context.words;
    final ids = [for (final update in updates) update.id];
    _memory.clear(ids, all: all);
    for (final update in updates) {
      if (update is RoutineUpdate && update.isUnread) {
        unawaited(_markRead(update.routine));
      }
    }
    showFcNotice(
      context,
      words.inboxCleared,
      action: words.appUndo,
      onAction: () => _memory.restore(ids),
    );
  }

  /// What was cleared away here is not news on other devices either.
  Future<void> _markRead(Routine routine) async {
    final machine = ref.read(fleetProvider).find(routine.machineId);
    try {
      await machine?.routines?.markRead(routine);
    } on Trouble {
      // It is gone from this list all the same.
    }
  }

  @override
  Widget build(BuildContext context) => Timely(
    staleAfter: () => listTimesStaleAfter(ref.read(nowProvider)(), [
      for (final need in ref.read(needsProvider).value) need.since,
      for (final update in _updates) update.at,
    ]),
    builder: _build,
  );

  Widget _build(BuildContext context) {
    final words = context.words;
    final needs = ref.watch(needsProvider).watch(context);
    _announce(needs);
    _memory.changes.watch(context);
    final all = _watchUpdates(context);
    final updates = _memory.shown(all);
    _see(updates);
    final isQuiet = needs.isEmpty && updates.isEmpty;
    return FcPage(
      title: words.appInbox,
      maxWidth: FcSpace.column,
      onRefresh: _refresh,
      slivers: [
        SliverToBoxAdapter(
          child: LinkLine(
            ref.watch(fleetProvider).machines.watch(context),
            namesBlocked: false,
          ),
        ),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (needs.isNotEmpty)
                PlainHeader(
                  words.inboxNeedsYou,
                  semanticLabel: words.appInboxBadge(needs.length),
                  isLive: _hasNews,
                ),
              // Also there without any: it tells what became of the last one.
              NeedsView(needs, key: const ValueKey('needs')),
              if (needs.isEmpty && !isQuiet) const _Quiet(),
            ],
          ),
        ),
        if (isQuiet)
          SliverFillRemaining(
            hasScrollBody: false,
            child: FcEmpty(
              icon: FcIcon.check,
              title: words.inboxQuiet,
              text: words.inboxQuietText,
            ),
          ),
        if (updates.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: PlainHeader(
              words.inboxUpdates,
              trailing: FcButton(
                label: words.inboxClear,
                kind: FcButtonKind.plain,
                size: FcButtonSize.small,
                onPressed: () => _clear(updates, all),
              ),
            ),
          ),
          SliverList.builder(
            itemCount: updates.length,
            findChildIndexCallback: (key) {
              final index = updates.indexWhere(
                (update) => ValueKey(update.id) == key,
              );
              return index < 0 ? null : index;
            },
            itemBuilder: (context, index) => UpdateRow(
              updates[index],
              key: ValueKey(updates[index].id),
              isNew: switch (updates[index]) {
                RoutineUpdate(isUnread: true) => true,
                final update => _new.contains(update.id),
              },
              isLast: index == updates.length - 1,
              onClear: () => _clear([updates[index]], all),
            ),
          ),
        ],
      ],
    );
  }
}

/// Nothing waits, but there is something to read below.
class _Quiet extends StatelessWidget {
  const _Quiet();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: FcSpace.x4,
      vertical: FcSpace.x3,
    ),
    child: Row(
      spacing: FcSpace.x3,
      children: [
        const NeedSign(FcIcon.check, tone: FcTone.success),
        Expanded(
          child: WholeWords(
            context.words.inboxQuietShort,
            style: context.type.body.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}
