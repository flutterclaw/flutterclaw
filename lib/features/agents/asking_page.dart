import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/tool_names.dart';
import '../../app/parts/attempt.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/approval_words.dart';
import 'parts/changes.dart';
import 'parts/known_agent.dart';
import 'parts/rule_row.dart';
import 'parts/rules_for_all.dart';

/// When an agent asks first, and what it may always do.
class AskingPage extends StatelessWidget {
  const AskingPage({required this.machineId, required this.agentId, super.key});

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _AskingView(own),
  );
}

class _AskingView extends StatefulWidget {
  const _AskingView(this.own);

  final OwnAgent own;

  @override
  State<_AskingView> createState() => _AskingViewState();
}

class _AskingViewState extends State<_AskingView> with Acting {
  Future<void> _choose(ApprovalMode mode) async {
    final OwnAgent(:profile, :home) = widget.own;
    if (mode == profile.approvalMode) return;
    final words = context.words;
    if (mode == ApprovalMode.off) {
      final isSure = await showFcConfirm(
        context,
        title: words.agentsAskNeverTitle(profile.name),
        message: words.agentsAskNeverWarning,
        confirm: words.agentsAskNeverConfirm,
        destructive: true,
      );
      if (!isSure || !mounted) return;
    }
    await act(
      () => home.change(
        profile.id,
        (agent) => agent.copyWith(approvalMode: mode),
      ),
    );
  }

  Future<void> _remove(ApprovalRule rule) async {
    final OwnAgent(:profile, :home) = widget.own;
    // Gone already, and only the row is still there.
    if (!home.rules.value.any((other) => other.id == rule.id)) return;
    final words = context.words;
    // Nobody can be asked in a routine, and an agent that never asks does not
    // begin to.
    final asksAgain =
        rule.routineId == null && profile.approvalMode != ApprovalMode.off;
    await act(
      () => home.removeRule(rule.id),
      key: rule.id,
      done: asksAgain
          ? words.agentsRuleRemoved(profile.name)
          : words.agentsRuleTakenBack,
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final OwnAgent(:agent, :profile, :home) = widget.own;
    final rules = [
      for (final rule in home.rules.watch(context))
        if (rule.agentId == profile.id) rule,
    ];
    final routines = {
      for (final routine
          in agent.machine.routines?.all.watch(context) ?? const <Routine>[])
        routine.id: routine.name,
    };
    return FcPage(
      title: words.agentsAsking,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: FcSection(
            header: words.agentsAskHeader(profile.name),
            footer: words.agentsAskFooter,
            children: [
              for (final mode in ApprovalMode.values)
                FcCheckRow.single(
                  title: words.approvalMode(mode),
                  subtitle: words.aboutApprovalMode(mode),
                  selected: profile.approvalMode == mode,
                  onTap: isBusy() ? null : () => _choose(mode),
                ),
            ],
          ),
        ),
        // They count for routines, whatever is chosen above.
        if (rules.isNotEmpty)
          FcSliverSection(
            header: words.agentsRules,
            footer: words.agentsRulesMore(profile.name),
            itemCount: rules.length,
            itemBuilder: (context, index) => _Rule(
              key: ValueKey(rules[index].id),
              rule: rules[index],
              routine: routines[rules[index].routineId],
              isBusy: isBusy(rules[index].id),
              onRemove: () => _remove(rules[index]),
            ),
          )
        else if (profile.approvalMode != ApprovalMode.off)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.agentsRules,
              children: [
                FcRow(
                  title: words.agentsRulesNone,
                  subtitle: words.agentsRulesNoneMore,
                ),
              ],
            ),
          ),
        SliverToBoxAdapter(child: RulesForAll(agentId: profile.id)),
      ],
    );
  }
}

/// Something the user has allowed for good.
class _Rule extends StatelessWidget {
  const _Rule({
    required this.rule,
    required this.routine,
    required this.isBusy,
    required this.onRemove,
    super.key,
  });

  final ApprovalRule rule;

  /// The name of the routine it is for. Null for other rules, and until the
  /// routines are known.
  final String? routine;
  final bool isBusy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    return RuleRow(
      title: rule.routineId != null
          ? words.nameOfToolInRoutine(rule.toolName)
          : rule.label == rule.toolName
          ? words.nameOfTool(rule.toolName)
          // Made from what the agent asked for, so it may contain anything.
          : _asTitle(words.revealed(rule.label)),
      subtitle: switch (rule) {
        ApprovalRule(routineId: _?) => switch (routine) {
          final name? => words.agentsRuleOnlyIn(words.revealed(name)),
          null => words.agentsRuleOnlyInOne,
        },
        ApprovalRule(lastUsedAt: final at?) => words.agentsRuleUsed(
          when.within.full(at),
        ),
        _ => words.agentsRuleSince(when.within.day(rule.createdAt)),
      },
      button: words.agentsRuleRemove,
      isBusy: isBusy,
      onPressed: onRemove,
    );
  }

  /// What is allowed is named inside of sentences elsewhere: "adding contacts".
  static String _asTitle(String label) =>
      label.isEmpty ? label : label.replaceRange(0, 1, label[0].toUpperCase());
}
