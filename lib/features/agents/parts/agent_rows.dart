import 'dart:async';

import 'package:fc_client/fc_client.dart' show Ability, MachineInfo;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'approval_words.dart';
import 'known_agent.dart';
import 'large_text.dart';
import 'model_names.dart';
import 'revisions.dart';
import 'skill_shelf.dart';
import 'traits.dart';

/// What defines an agent of this phone. Each row says how it is now, and leads to
/// the page that changes it.
class OwnAgentRows extends StatefulWidget {
  const OwnAgentRows(this.own, {super.key});

  final OwnAgent own;

  @override
  State<OwnAgentRows> createState() => _OwnAgentRowsState();
}

class _OwnAgentRowsState extends State<OwnAgentRows> {
  AgentTraits _traits = const AgentTraits();
  late final _revisions = revisionsOf(context);
  late int _revision;
  int _run = 0;

  PhoneAgents get _home => widget.own.home;
  String get _id => widget.own.profile.id;

  @override
  void initState() {
    super.initState();
    _revision = _revisions.of(_id);
    _revisions.addListener(_check);
    unawaited(_read());
  }

  @override
  void didUpdateWidget(OwnAgentRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.own.profile != widget.own.profile) unawaited(_read());
  }

  @override
  void dispose() {
    _revisions.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final revision = _revisions.of(_id);
    if (revision == _revision) return;
    _revision = revision;
    unawaited(_read());
  }

  Future<void> _read() async {
    final run = ++_run;
    final traits = await AgentTraits.read(_home, _id);
    if (mounted && run == _run) setState(() => _traits = traits);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final (:agent, :profile, home: _) = widget.own;
    final machineId = agent.machineId;
    Widget row(FcIcon icon, String title, String? value, Spot spot) => FcRow(
      icon: icon,
      title: title,
      value: value,
      onTap: () => context.open(spot),
    );
    final AgentTraits(:soul, tools: sets) = _traits;
    final usable = sets?.difference(profile.disabledToolsets).length;
    return SliverList.list(
      children: [
        FcSection(
          header: words.agentsWho(profile.name),
          children: [
            FcRow(
              icon: FcIcon.profile,
              title: words.agentsPersonality,
              // The agent can write there too, so it is quoted.
              subtitle: soul == null || soul.isEmpty
                  ? null
                  : words.agentsPersonalityQuote(soul),
              maxSubtitleLines: linesFor(context, 2),
              value: soul != null && soul.isEmpty
                  ? words.agentsPersonalityNone
                  : null,
              onTap: () => context.open(PersonalitySpot(machineId, _id)),
            ),
            row(
              FcIcon.memory,
              words.agentsMemory,
              _traits.memories?.let(words.agentsMemoryCount),
              MemorySpot(machineId, _id),
            ),
            row(
              FcIcon.skill,
              words.agentsSkills,
              _traits.skills?.let(words.agentsSkillsCount),
              SkillsSpot(machineId, _id),
            ),
            row(
              FcIcon.files,
              words.agentsFiles,
              _traits.files?.let(words.agentsFilesCount),
              FilesSpot(machineId, _id),
            ),
          ],
        ),
        FcSection(
          header: words.agentsHow(profile.name),
          children: [
            row(
              FcIcon.model,
              words.agentsModel,
              modelName(context, agent.machine, profile.model?.toString()),
              AgentModelSpot(machineId, _id),
            ),
            row(
              FcIcon.tool,
              words.agentsAbilities,
              usable == null
                  ? null
                  : usable == sets!.length
                  ? words.agentsAbilitiesAll
                  : words.agentsAbilitiesSome(usable, sets.length),
              AbilitiesSpot(machineId, _id),
            ),
            row(
              FcIcon.approval,
              words.agentsAsking,
              words.approvalMode(profile.approvalMode),
              AskingSpot(machineId, _id),
            ),
          ],
        ),
      ],
    );
  }
}

/// What another machine tells about its agent.
class OtherAgentRows extends StatelessWidget {
  const OtherAgentRows(this.agent, {super.key});

  final KnownAgent agent;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final KnownAgent(:machineId, :id, :machine) = agent;
    final info = machine.info.watch(context);
    final model = modelName(context, machine, agent.summary.model);
    final shelf = SkillShelf.of(agent);
    final skills = switch (shelf) {
      MachineShelf(:final all) => all.watch(context),
      _ => null,
    };
    return SliverList.list(
      children: [
        FcSection(
          header: words.agentsWho(agent.name),
          footer: words.agentsElsewhereMore(_nameOf(info)),
          children: [
            FcRow(
              icon: FcIcon.model,
              title: words.agentsModel,
              value: model ?? words.agentsModelUnknown,
            ),
            if (skills != null && info.can(Ability.skills))
              FcRow(
                icon: FcIcon.skill,
                title: words.agentsSkills,
                value: skills.isEmpty
                    ? null
                    : words.agentsSkillsCount(
                        skills
                            .where((s) => s.isEnabled && s.missing.isEmpty)
                            .length,
                      ),
                onTap: () => context.open(SkillsSpot(machineId, id)),
              ),
          ],
        ),
        FcSection(
          children: [
            FcRow(
              icon: FcIcon.phone,
              title: words.agentsLending,
              onTap: () => context.open(LendingToSpot(machineId, id)),
            ),
          ],
        ),
      ],
    );
  }

  static String _nameOf(MachineInfo info) => info.name;
}

extension _Let<T extends Object> on T {
  R let<R>(R Function(T value) use) => use(this);
}
