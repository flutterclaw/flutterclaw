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

/// Shows [report] in a sheet. What can be done about it leads to its place.
Future<void> showMovedIn(
  BuildContext context,
  MigrationReport report, {
  required String title,
}) {
  final navigator = AppNavigator.of(context);
  return showFcSheet<void>(
    context,
    title: title,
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

/// How much of everything there is, in words.
List<(FcIcon, String)> arrivedOf(MigrationCounts counts, Words words) => [
  if (counts.agents > 0)
    (FcIcon.agents, words.welcomeMovedAgents(counts.agents)),
  if (counts.chats > 0) (FcIcon.chats, words.welcomeMovedChats(counts.chats)),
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

/// [report] in one line: how much has arrived, or the first thing to know about
/// it. Null when there is nothing to say.
String? movedInShort(MigrationReport report, Words words, NameOf nameOf) =>
    switch (arrivedOf(report.counts, words)) {
      [] => movedNotes(report.notices, words, nameOf).firstOrNull?.title,
      final arrived => words.row([for (final (_, text) in arrived) text]),
    };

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
    // What was said about these is settled. A server that asks for no key works
    // without the one that is missing, or does not.
    final accounts = {
      for (final account in phone.accounts.all.watch(context))
        if (account.isConfigured &&
            (account.accountLabel != null ||
                !account.auth.contains(ProviderAuth.none)))
          account.id,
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
      ?linuxNote(
        words,
        isOldThere: facts.hasOldLinux,
        linux: ref.watch(linuxProvider).state.watch(context),
      ),
    ];
    final unclaimed = [
      for (final channel in channels)
        if (channel.unclaimed.isNotEmpty) channel,
    ];
    final arrived = arrivedOf(report.counts, words);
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
