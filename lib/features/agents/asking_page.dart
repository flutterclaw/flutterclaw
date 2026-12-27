import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/approval_words.dart';
import 'parts/changes.dart';
import 'parts/known_agent.dart';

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
    await act(
      () => home.removeRule(rule.id),
      key: rule.id,
      done: context.words.agentsRuleRemoved(profile.name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final OwnAgent(:profile, :home) = widget.own;
    final rules = [
      for (final rule in home.rules.watch(context))
        if (rule.agentId == profile.id) rule,
    ];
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
        if (profile.approvalMode != ApprovalMode.off)
          if (rules.isEmpty)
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
            )
          else
            FcSliverSection(
              header: words.agentsRules,
              footer: words.agentsRulesMore(profile.name),
              itemCount: rules.length,
              itemBuilder: (context, index) => _Rule(
                key: ValueKey(rules[index].id),
                rule: rules[index],
                isBusy: isBusy(rules[index].id),
                onRemove: () => _remove(rules[index]),
              ),
            ),
      ],
    );
  }
}

/// Something the user has allowed for good.
class _Rule extends StatelessWidget {
  const _Rule({
    required this.rule,
    required this.isBusy,
    required this.onRemove,
    super.key,
  });

  final ApprovalRule rule;
  final bool isBusy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    return FcRow(
      // Made from what the agent asked for, so it may contain anything.
      title: _asTitle(words.revealed(rule.label)),
      subtitle: switch (rule.lastUsedAt) {
        final at? => words.agentsRuleUsed(when.full(at)),
        null => words.agentsRuleSince(when.day(rule.createdAt)),
      },
      trailing: FcButton(
        label: words.agentsRuleRemove,
        kind: FcButtonKind.plain,
        size: FcButtonSize.small,
        busy: isBusy,
        onPressed: onRemove,
      ),
    );
  }

  /// What is allowed is named inside of sentences elsewhere: "adding contacts".
  static String _asTitle(String label) =>
      label.isEmpty ? label : label.replaceRange(0, 1, label[0].toUpperCase());
}
