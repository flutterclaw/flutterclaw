import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/parts/phone_gate.dart' show PhoneGate;
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// An agent with what this app may do with it.
///
/// An agent of this phone has a [profile] and can be changed completely. Of an
/// agent of another machine only the [summary] is known, and what its machine
/// offers for all of its agents.
@immutable
final class KnownAgent {
  const KnownAgent.elsewhere(this.machine, this.summary)
    : profile = null,
      home = null;

  /// The [profile] is newer than what the list of the machine says, so it wins.
  KnownAgent.here(
    this.machine,
    PhoneAgents this.home,
    AgentProfile this.profile,
  ) : summary = AgentSummary(
        machineId: machine.id,
        id: profile.id,
        name: profile.name,
        emoji: profile.emoji.isEmpty ? null : profile.emoji,
        description: profile.description.isEmpty ? null : profile.description,
        model: profile.model?.toString(),
        isDefault: profile.isDefault,
        revision: profile.revision,
      );

  /// Null when the agent is gone, or was never there. Only for use while
  /// building.
  static KnownAgent? watch(
    BuildContext context,
    WidgetRef ref, {
    required String machineId,
    required String agentId,
  }) {
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.id == machineId)
        .firstOrNull;
    if (machine == null) return null;
    return allOf(
      context,
      ref,
      machine,
    ).where((agent) => agent.id == agentId).firstOrNull;
  }

  /// All agents of [machine], the default one first. Only for use while
  /// building.
  static List<KnownAgent> allOf(
    BuildContext context,
    WidgetRef ref,
    Machine machine,
  ) {
    final summaries = machine.agents.all.watch(context);
    if (machine.kind == MachineKind.phone) {
      final home = ref.watch(thisPhoneProvider).agents;
      final profiles = home.all.watch(context);
      // While the phone starts, only the list from the last time is there.
      if (profiles.isNotEmpty) {
        return [
          for (final profile in profiles)
            KnownAgent.here(machine, home, profile),
        ];
      }
    }
    return [
      for (final summary in summaries) KnownAgent.elsewhere(machine, summary),
    ];
  }

  final Machine machine;
  final AgentSummary summary;

  /// Null for agents of other machines.
  final AgentProfile? profile;

  /// Where the agent is changed. There whenever [profile] is.
  final PhoneAgents? home;

  String get machineId => machine.id;
  String get id => summary.id;
  String get name => summary.name;
  String? get emoji => summary.emoji;
  String? get description => summary.description;

  /// Whether everything about it can be changed here.
  bool get isOurs => profile != null;

  @override
  bool operator ==(Object other) =>
      other is KnownAgent &&
      other.machine == machine &&
      other.summary == summary &&
      other.profile == profile;

  @override
  int get hashCode => Object.hash(machine, summary, profile);
}

/// An agent that can be changed here, taken apart for the pages that do so.
typedef OwnAgent = ({KnownAgent agent, AgentProfile profile, PhoneAgents home});

/// Finds the agent of a page, and stands in for the page when there is none.
class OfAgent extends ConsumerWidget {
  const OfAgent({
    required this.machineId,
    required this.agentId,
    required this.builder,
    super.key,
  }) : _ownBuilder = null;

  /// For pages about something that only agents of this phone tell.
  const OfAgent.own({
    required this.machineId,
    required this.agentId,
    required Widget Function(BuildContext context, OwnAgent own) builder,
    super.key,
  }) : builder = null,
       _ownBuilder = builder;

  final String machineId;
  final String agentId;
  final Widget Function(BuildContext context, KnownAgent agent)? builder;
  final Widget Function(BuildContext context, OwnAgent own)? _ownBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final agent = KnownAgent.watch(
      context,
      ref,
      machineId: machineId,
      agentId: agentId,
    );
    final gone = _Nobody(title: words.agentsGone, text: words.agentsGoneMore);
    if (agent?.profile == null && machineId == phoneMachineId) {
      // While the phone starts, nobody knows yet what can be changed.
      return PhoneGate(title: '', child: gone);
    }
    if (agent == null) return gone;
    if (builder case final builder?) return builder(context, agent);
    if (agent case KnownAgent(:final profile?, :final home?)) {
      return _ownBuilder!(context, (
        agent: agent,
        profile: profile,
        home: home,
      ));
    }
    return _Nobody(
      title: words.agentsElsewhere(agent.name),
      text: words.agentsElsewhereMore(agent.machine.nameWithin(context)),
    );
  }
}

class _Nobody extends StatelessWidget {
  const _Nobody({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => FcPage(
    title: '',
    grouped: true,
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: FcEmpty(icon: FcIcon.agents, title: title, text: text),
      ),
    ],
  );
}
