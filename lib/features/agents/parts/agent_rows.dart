import 'dart:async';

import 'package:fc_client/fc_client.dart' show Ability;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../accounts/account_facts.dart';
import '../../accounts/health_words.dart';
import 'approval_words.dart';
import 'known_agent.dart';
import 'model_names.dart';
import 'revisions.dart';
import 'skill_shelf.dart';
import 'traits.dart';

/// What defines an agent of this phone. Each row says how it is now, and leads to
/// the page that changes it. Those that few people need are folded away.
class OwnAgentRows extends ConsumerStatefulWidget {
  const OwnAgentRows(this.own, {super.key});

  final OwnAgent own;

  @override
  ConsumerState<OwnAgentRows> createState() => _OwnAgentRowsState();
}

class _OwnAgentRowsState extends ConsumerState<OwnAgentRows> {
  AgentTraits _traits = const AgentTraits();
  late final _revisions = revisionsOf(context);
  late int _revision;
  int _run = 0;
  StreamSubscription<Object?>? _rules;

  /// What the user chose about the folded rows. Null until then.
  bool? _chosen;

  /// Whether one of them had a problem to show. It stays so, or the rows would
  /// vanish as soon as it is mended.
  bool _hadTrouble = false;

  PhoneAgents get _home => widget.own.home;
  String get _id => widget.own.profile.id;

  @override
  void initState() {
    super.initState();
    _revision = _revisions.of(_id);
    _revisions.addListener(_check);
    // A rule for all agents decides about what each can use.
    _rules = ref
        .read(thisPhoneProvider)
        .settings
        .all
        .changes
        .listen((_) => unawaited(_read()));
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
    unawaited(_rules?.cancel());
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

  /// Opens or folds, and scrolls to what has come below the screen.
  void _fold(BuildContext section, {required bool isOpen}) {
    setState(() => _chosen = !isOpen);
    if (isOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!section.mounted) return;
      final box = section.findRenderObject()! as RenderBox;
      final motion = section.fc.motion;
      // Also clear of what lies over the lower edge of the window.
      final covered = MediaQuery.paddingOf(section).bottom;
      box.showOnScreen(
        rect: EdgeInsets.only(bottom: covered)
            .inflateRect(Offset.zero & box.size),
        duration: motion.duration(FcMove.regular),
        curve: motion.curve,
      );
    });
  }

  /// Why the account of [model] cannot answer until the user does something.
  AccountHealth? _troubleOf(ModelRef? model) {
    final accounts = ref.watch(thisPhoneProvider).accounts.all.watch(context);
    // None are known while the phone starts.
    if (model == null || accounts.isEmpty) return null;
    final account = accounts
        .where((account) => account.id == model.provider)
        .firstOrNull;
    final health = account == null
        ? AccountHealth.notConnected
        : healthOf(account);
    return health.needsUser || health == AccountHealth.notConnected
        ? health
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final (:agent, :profile, home: _) = widget.own;
    final machineId = agent.machineId;
    final model = profile.model ?? usualModel(context, ref);
    final trouble = _troubleOf(model);
    if (trouble != null) _hadTrouble = true;
    final isOpen = _chosen ?? _hadTrouble;
    Widget row(FcIcon icon, String title, String? value, Spot spot) => FcRow(
      icon: icon,
      title: title,
      value: value,
      onTap: () => context.open(spot),
    );
    final AgentTraits(:soul, :tools, :forbidden) = _traits;
    final linux = ref.watch(linuxProvider).state.watch(context);
    // What this phone cannot have at all is not on the page either.
    final sets = tools?.difference({if (linux is LinuxUnsupported) 'terminal'});
    final usable = sets
        ?.difference(profile.disabledToolsets)
        .difference(forbidden)
        .length;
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
              maxSubtitleLines: 2,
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
              // However many there are, it may not read any.
              profile.disabledToolsets.contains('skills') ||
                      forbidden.contains('skills')
                  ? words.agentsSkillOff
                  : _traits.skills?.let(words.agentsSkillsCount),
              SkillsSpot(machineId, _id),
            ),
          ],
        ),
        Builder(
          builder: (section) => FcSection(
            children: [
              FcRow(
                icon: FcIcon.advanced,
                title: words.agentsAdvanced,
                subtitle: isOpen
                    ? null
                    : trouble == null
                    ? words.agentsAdvancedMore
                    : words.row([
                        words.agentsModel,
                        words.accountState(trouble),
                      ]),
                subtitleTone: !isOpen && trouble != null
                    ? FcTone.needsYou
                    : null,
                trailing: FcRowArrow.fold(isOpen: isOpen),
                disclosure: false,
                onTap: () => _fold(section, isOpen: isOpen),
              ),
              if (isOpen) ...[
                row(
                  FcIcon.files,
                  words.agentsFiles,
                  _traits.files?.let(words.agentsFilesCount),
                  FilesSpot(machineId, _id),
                ),
                FcRow(
                  icon: FcIcon.model,
                  title: words.agentsModel,
                  subtitle: trouble == null
                      ? null
                      : words.accountState(trouble),
                  subtitleTone: trouble == null ? null : FcTone.needsYou,
                  value: modelName(context, agent.machine, model?.toString()),
                  onTap: () => context.open(AgentModelSpot(machineId, _id)),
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
            ],
          ),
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
          footer: words.agentsElsewhereMore(machine.nameWithin(context)),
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
}

extension _Let<T extends Object> on T {
  R let<R>(R Function(T value) use) => use(this);
}
