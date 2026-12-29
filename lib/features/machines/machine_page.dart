import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/name_in_bar.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../lending/machine_lending.dart';
import '../server/server_page.dart';
import 'flow/examination.dart';
import 'notify.dart';
import 'parts/checkup_view.dart';
import 'parts/find_guide.dart';
import 'parts/machine_state.dart';
import 'parts/remove.dart';
import 'parts/rename.dart';
import 'parts/trouble_help.dart';

/// One machine.
class MachinePage extends ConsumerWidget {
  const MachinePage({required this.machineId, super.key});

  final String machineId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.id == machineId)
        .firstOrNull;
    if (machine == null) {
      final words = context.words;
      return FcPage(
        title: words.machinesTitle,
        grouped: true,
        child: Center(
          child: SingleChildScrollView(
            child: FcEmpty(
              icon: FcIcon.computer,
              title: words.machinesGone,
              text: words.machinesGoneWhy,
            ),
          ),
        ),
      );
    }
    return machine.kind == MachineKind.phone
        ? const ServerPage(isDestination: false)
        : _MachineView(
            machine,
            // Another object takes its place when the address changes.
            key: ObjectKey(machine),
            // This page is still there when the machine no longer is.
            onRemove: () async {
              final fleet = ref.read(fleetProvider);
              final isGone = await removeMachine(context, fleet, machine);
              if (isGone && context.mounted) context.leave();
            },
          );
  }
}

class _MachineView extends ConsumerStatefulWidget {
  const _MachineView(this.machine, {required this.onRemove, super.key});

  final Machine machine;
  final VoidCallback onRemove;

  @override
  ConsumerState<_MachineView> createState() => _MachineViewState();
}

class _MachineViewState extends ConsumerState<_MachineView> with NameInBar {
  late final Examination _examination = Examination(
    ref.read(fleetProvider),
    machine,
  );

  Machine get machine => widget.machine;

  @override
  void dispose() {
    _examination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final info = machine.info.watch(context);
    final state = MachineState.watch(context, machine);
    final program = machine.kind.programName ?? '';
    final rename = FcAction(
      label: words.appRename,
      icon: FcIcon.edit,
      onSelected: () =>
          unawaited(renameMachine(context, ref.read(fleetProvider), machine)),
    );
    return FcPage(
      title: inBar(info.name),
      grouped: true,
      controller: scroll,
      items: [
        FcBarItem(
          id: 'more',
          label: words.appMore,
          icon: FcIcon.more,
          menu: [
            rename,
            FcAction(
              label: words.linkFix,
              icon: FcIcon.connection,
              onSelected: _examination.start,
            ),
            FcAction(
              label: words.machinesRemove,
              icon: FcIcon.delete,
              destructive: true,
              section: 1,
              onSelected: widget.onRemove,
            ),
          ],
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            key: headKey,
            nameKey: nameKey,
            icon: machine.kind.icon,
            title: info.name,
            subtitle: switch (info.version) {
              final version? => words.machinesProgram(program, version),
              null => program,
            },
            tone: state.tone,
            state: state.label,
          ),
        ),
        SliverToBoxAdapter(child: _Obstacle(machine, _examination)),
        SliverToBoxAdapter(child: CheckupView(_examination, machine)),
        _Agents(machine),
        SliverToBoxAdapter(
          child: MachineLending(machine, header: words.lendingTitle),
        ),
        if (info.address case final address?)
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcRow(
                  icon: FcIcon.link,
                  title: words.machinesAt,
                  subtitle: words.revealed(address),
                  maxSubtitleLines: 2,
                  onTap: () => context.cover(MoveMachineCover(machine.id)),
                ),
              ],
            ),
          ),
        SliverToBoxAdapter(child: _Notify(machine)),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: words.machinesRemove,
                icon: FcIcon.delete,
                destructive: true,
                onPressed: widget.onRemove,
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
      ],
    );
  }
}

/// Why the machine cannot be used at the moment, and what to do. Takes no room
/// when it can, or while the reason is being looked for.
class _Obstacle extends StatelessWidget {
  const _Obstacle(this.machine, this.examination);

  final Machine machine;
  final Examination examination;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: examination,
    builder: (context, _) {
      final words = context.words;
      final name = machine.nameIn(context);
      final link = machine.link.watch(context);
      final report = examination.report;
      final hasLooked = examination.isRunning || report != null;
      final saysSignIn = switch (report?.problem) {
        final problem? => needsSignIn(problem),
        null => false,
      };
      final Widget? card = switch (link) {
        LinkBlocked(:final trouble) when needsSignIn(trouble) && !saysSignIn =>
          FcBanner(
            tone: FcTone.danger,
            icon: FcIcon.lock,
            text: words.machinesSignedOutText(name),
            action: words.linkSignIn,
            onAction: () => context.cover(SignInAgainCover(machine.id)),
          ),
        _ when hasLooked => null,
        LinkBlocked(:final trouble) => TroubleHelp(
          trouble,
          kind: machine.kind,
          onRetry: machine.retry,
          onFind: () => showFindGuide(context, kind: machine.kind),
        ),
        // While it tries again, the reason for that stays.
        LinkWaiting(:final trouble) ||
        LinkConnecting(last: final trouble?) => FcBanner(
          tone: FcTone.danger,
          icon: FcIcon.offline,
          text: isSilent(trouble)
              ? words.machinesDownText(name)
              : words.trouble(trouble),
          action: words.linkFix,
          onAction: examination.start,
        ),
        LinkNoNetwork() => FcBanner(
          tone: FcTone.neutral,
          icon: FcIcon.offline,
          text: words.machinesOfflineText,
        ),
        LinkUp() || LinkResting() || LinkConnecting() => null,
      };
      return card == null
          ? const SizedBox(width: double.infinity)
          : Inset(top: FcSpace.x5, child: card);
    },
  );
}

class _Agents extends StatelessWidget {
  const _Agents(this.machine);

  final Machine machine;

  @override
  Widget build(BuildContext context) {
    final agents = machine.agents.all.watch(context);
    if (agents.isEmpty) return const SliverToBoxAdapter();
    return FcSliverSection(
      header: context.words.appAgents,
      itemCount: agents.length,
      itemBuilder: (context, index) {
        final agent = agents[index];
        final spot = AgentSpot(machine.id, agent.id);
        return FcRow(
          leading: OrbOf(agent),
          title: agent.name,
          subtitle: agent.description,
          maxSubtitleLines: 2,
          selected: context.showsBeside(spot),
          onTap: () => context.open(spot),
        );
      },
    );
  }
}

class _Notify extends ConsumerWidget {
  const _Notify(this.machine);

  final Machine machine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final setting = notifiesAbout(ref.watch(preferencesProvider), machine.id);
    return FcSection(
      children: [
        FcSwitchRow(
          icon: FcIcon.notifications,
          title: words.machinesNotify,
          subtitle: words.machinesNotifyWhy,
          value: setting.watch(context),
          onChanged: (value) => setting.value = value,
        ),
      ],
    );
  }
}
