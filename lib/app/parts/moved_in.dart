import 'dart:math' as math;

import 'package:fc_client/fc_client.dart' show MachineKind, Routine;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../navigation/app_navigator.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';
import 'moved_notes.dart';
import 'who_is_you.dart';

/// What has arrived from version 1, and what is different now.
class MovedInView extends ConsumerWidget {
  const MovedInView(
    this.report, {
    required this.onAddAccount,
    required this.onSettings,
    required this.onRoutine,
    this.heading,
    super.key,
  });

  final MigrationReport report;

  /// Gives the account with this id its key.
  final ValueChanged<String> onAddAccount;
  final ValueChanged<List<Spot>> onSettings;
  final ValueChanged<RoutineSpot> onRoutine;

  /// Null below a title that says it already.
  final Widget Function({required bool isComplete})? heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    // What was said about these is settled.
    final accounts = {
      for (final account in phone.accounts.all.watch(context))
        if (account.isConfigured) account.id,
    };
    final channels = [
      for (final channel in phone.channels.all.watch(context))
        if (channel.isConfigured) channel,
    ];
    final connected = {for (final channel in channels) channel.id};
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    final routines = machine?.routines?.all.watch(context) ?? const <Routine>[];
    final running = {for (final routine in routines) routine.id};
    final facts = ref.watch(factsProvider);
    final notes = [
      ...movedNotes(
        report.notices,
        words,
        namesOn(phone, routines),
        canWatchPlaces:
            phone.triggers.places.access.watch(context) !=
            PlaceAccess.unsupported,
      ).where(
        (note) =>
            !accounts.contains(note.providerId) &&
            !connected.contains(note.channelId) &&
            // Nothing has to be said about one that is gone or not here yet.
            (note.routineId == null || running.contains(note.routineId)),
      ),
      if (report.counts.channels > 0)
        ?messengersNote(words, isAndroid: facts.isAndroid),
      ?editionNote(
        words,
        isAndroid: facts.isAndroid,
        canControlScreen: facts.canControlScreen,
      ),
      ?linuxNote(
        words,
        isAndroid: facts.isAndroid,
        linux: ref.watch(linuxProvider).state.watch(context),
      ),
    ];
    final unclaimed = [
      for (final channel in channels)
        if (channel.unclaimed.isNotEmpty) channel,
    ];
    final counts = report.counts;
    final arrived = [
      if (counts.agents > 0)
        (FcIcon.agents, words.welcomeMovedAgents(counts.agents)),
      if (counts.chats > 0)
        (FcIcon.chats, words.welcomeMovedChats(counts.chats)),
      if (counts.memories > 0)
        (FcIcon.memory, words.welcomeMovedMemories(counts.memories)),
      if (counts.providers > 0)
        (FcIcon.key, words.welcomeMovedAccounts(counts.providers)),
      if (counts.routines > 0)
        (FcIcon.routines, words.welcomeMovedRoutines(counts.routines)),
      if (counts.skills > 0)
        (FcIcon.skill, words.welcomeMovedSkills(counts.skills)),
      if (counts.channels > 0)
        (FcIcon.message, words.welcomeMovedChannels(counts.channels)),
      if (counts.mcpServers > 0)
        (FcIcon.connection, words.welcomeMovedServices(counts.mcpServers)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?heading?.call(isComplete: notes.isEmpty && unclaimed.isEmpty),
        if (arrived.isNotEmpty) ...[
          const SizedBox(height: FcSpace.x6),
          _Arrived(arrived),
        ],
        if (notes.isNotEmpty || unclaimed.isNotEmpty || heading != null)
          FcSection(
            margin: const EdgeInsets.only(top: FcSpace.x6),
            header: notes.isEmpty && unclaimed.isEmpty
                ? null
                : words.welcomeMovedNotes,
            footer: heading == null ? null : words.welcomeMovedOld,
            children: [
              for (final channel in unclaimed)
                WhoIsYou(channel, key: ValueKey(channel.id)),
              for (final note in notes)
                FcRow(
                  icon: note.icon,
                  title: note.title,
                  subtitle: note.text,
                  onTap: switch (note) {
                    MovedNote(:final providerId?) => () => onAddAccount(
                      providerId,
                    ),
                    MovedNote(:final routineId?) => () => onRoutine(
                      RoutineSpot(machine!.id, routineId),
                    ),
                    MovedNote(:final opens?) => () => context.cover(opens),
                    MovedNote(:final settings) when settings.isNotEmpty =>
                      () => onSettings(settings),
                    _ => null,
                  },
                ),
            ],
          ),
      ],
    );
  }
}

/// How much of everything there is: in two columns, if each has its line there.
class _Arrived extends StatelessWidget {
  const _Arrived(this.things);

  final List<(FcIcon, String)> things;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final symbol = symbolSize(context, 22);
    final style = fc.type.body.copyWith(color: fc.colors.text);
    final longest = [
      for (final (_, text) in things) widthOfText(context, text, style),
    ].reduce(math.max);
    // The last space is between the columns.
    final needed = symbol + FcSpace.x3 + longest + FcSpace.x2;
    return FcCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final perRow = constraints.maxWidth >= 2 * needed ? 2 : 1;
          final width = constraints.maxWidth / perRow;
          return Wrap(
            runSpacing: FcSpace.x4,
            children: [
              for (final (icon, text) in things)
                SizedBox(
                  width: width,
                  child: Row(
                    children: [
                      FcIconView(icon, size: symbol, color: fc.colors.accent),
                      const SizedBox(width: FcSpace.x3),
                      Expanded(child: WholeWords(text, style: style)),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
