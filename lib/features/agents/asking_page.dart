import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show ScreenPermission;
import 'package:flutter/widgets.dart';

import '../../app/look/tool_names.dart';
import '../../app/look/tool_rules.dart';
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
    await act(
      () => home.removeRule(rule.id),
      key: rule.id,
      done: switch (rule) {
        // It had no effect, so nothing changes.
        ApprovalRule(counts: false) => words.agentsRuleTakenBack,
        ApprovalRule(ruleForAll: RuleEffect.allow) =>
          words.agentsRuleStillAllowed,
        // Nobody can be asked in a routine, and an agent that never asks does not
        // begin to.
        ApprovalRule(routineId: _?) => words.agentsRuleTakenBack,
        _ when profile.approvalMode == ApprovalMode.off =>
          words.agentsRuleTakenBack,
        _ => words.agentsRuleRemoved(profile.name),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final OwnAgent(:agent, :profile, :home) = widget.own;
    final all = home.rules.watch(context);
    final rules = [
      for (final rule in all)
        if (rule.agentId == profile.id && rule.routineId == null) rule,
    ];
    final inRoutines = [
      for (final rule in all)
        if (rule.agentId == profile.id && rule.routineId != null) rule,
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
          _list(
            rules,
            header: words.agentsRulesAlways(profile.name),
            footer: joinSentences([
              words.agentsRulesMore(profile.name),
              if (profile.approvalMode != ApprovalMode.off)
                words.agentsRulesStrangers,
            ]),
          )
        else if (profile.approvalMode != ApprovalMode.off)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.agentsRulesAlways(profile.name),
              children: [
                FcRow(
                  title: words.agentsRulesNone,
                  subtitle: words.agentsRulesNoneMore,
                ),
              ],
            ),
          ),
        if (inRoutines.isNotEmpty)
          _list(
            inRoutines,
            header: words.agentsRulesRoutines(profile.name),
            footer: words.agentsRulesRoutinesMore(profile.name),
            routines: routines,
          ),
        SliverToBoxAdapter(child: RulesForAll(agentId: profile.id)),
      ],
    );
  }

  Widget _list(
    List<ApprovalRule> rules, {
    required String header,
    required String footer,
    Map<String, String> routines = const {},
  }) => FcSliverSection(
    header: header,
    footer: footer,
    itemCount: rules.length,
    itemBuilder: (context, index) => _Rule(
      key: ValueKey(rules[index].id),
      rule: rules[index],
      routine: routines[rules[index].routineId],
      isBusy: isBusy(rules[index].id),
      onRemove: () => _remove(rules[index]),
    ),
  );
}

/// Something the user has allowed for good. The title is what it is about and
/// not what is done, so that it does not read as if that happened now.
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
    final when = When.of(context).within;
    // Made from what the agent asked for, so it may contain anything.
    final what =
        rule.label == rule.toolName ||
            rule.routineId != null &&
                rule.site == null &&
                ScreenPermission.of(rule.toolName, rule.scope) == null
        ? null
        : words.revealed(rule.label);
    final title = rule.routineId == null
        ? words.nameOfTool(rule.toolName)
        : words.nameOfToolInRoutine(rule.toolName);
    final place = switch (rule.routineId) {
      null => null,
      _ => switch (routine) {
        final name? => words.agentsRuleOnlyIn(words.revealed(name)),
        null => words.agentsRuleOnlyInOne,
      },
    };
    return RuleRow(
      title: title,
      subtitle: [
        if (what != null) words.agentsRuleAllowed(what),
        ?place,
        if (rule.routineId == null && !rule.reachesRoutines)
          words.agentsRuleInChats,
        switch (rule) {
          ApprovalRule(gap: PermissionGap.toolsOff) => words.agentsRuleToolsOff,
          ApprovalRule(gap: PermissionGap.toolChanged) =>
            words.agentsRuleChanged,
          ApprovalRule(
            ruleForAll: final stricter? && (RuleEffect.ask || RuleEffect.deny),
          ) =>
            words.agentsRuleOverruled(words.ruleChoice(stricter)),
          ApprovalRule(lastUsedAt: final at?) => words.agentsRuleUsed(
            when.full(at),
          ),
          _ => words.agentsRuleSince(when.day(rule.createdAt)),
        },
      ].join('\n'),
      about: [title, ?(what ?? place)].join(', '),
      button: words.agentsRuleRemove,
      isBusy: isBusy,
      onPressed: onRemove,
    );
  }
}
