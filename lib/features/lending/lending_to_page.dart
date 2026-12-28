import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show AgentSummary, Machine, MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/abilities.dart';
import '../../app/look/machines.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/lend_card.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'ability_sheet.dart';
import 'borrowers.dart';
import 'history_row.dart';
import 'lending_model.dart';
import 'lending_obstacle.dart';
import 'lending_watch.dart';

/// What one agent can use on this phone.
class LendingToPage extends ConsumerStatefulWidget {
  const LendingToPage({
    required this.machineId,
    required this.agentId,
    super.key,
  });

  final String machineId;
  final String agentId;

  @override
  ConsumerState<LendingToPage> createState() => _LendingToPageState();
}

class _LendingToPageState extends ConsumerState<LendingToPage> with Acting {
  Future<void> _reset(Borrower borrower) async {
    final book = ref.read(lendingProvider).book;
    final before = book.rulesOf(borrower);
    final standard = standardFor(book, borrower);
    final words = context.words;
    final done = await act(
      () => book.setRules(borrower, standard),
      key: 'reset',
    );
    if (!done || !mounted) return;
    showFcNotice(
      context,
      words.lendingResetDone,
      action: context.strings.undo,
      onAction: () =>
          unawaited(attempt(context, () => book.setRules(borrower, before))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(phoneProvider);
    final lending = ref.watch(lendingProvider);
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.id == widget.machineId)
        .firstOrNull;
    if (machine == null) {
      return FcPage(
        title: words.lendingTitle,
        grouped: true,
        child: Center(
          child: FcEmpty(icon: FcIcon.computer, title: words.lendingToGone),
        ),
      );
    }
    return LendingWatch(
      book: lending.book,
      phone: phone,
      builder: (context) => FcPage(
        title: words.lendingTitle,
        grouped: true,
        slivers: _slivers(context, machine, phone),
      ),
    );
  }

  List<Widget> _slivers(BuildContext context, Machine machine, Phone phone) {
    final words = context.words;
    final lending = ref.watch(lendingProvider);
    final book = lending.book;
    final isLent = book.isLent(machine.id);
    final borrower = machine.borrower(widget.agentId);
    final rules = book.rulesOf(borrower);
    final margin = FcWidth.of(context).margin;
    final waiting = [
      for (final open in lending.requests.watch(context))
        if (open.request.borrower == borrower) open,
    ];
    final abilities = machine.kind.lendable(phone.abilities);
    final who = machine.borrowerIn(context, borrower);
    return [
      SliverToBoxAdapter(
        child: borrower.agentId == null
            ? PageHead(
                icon: machine.kind.icon,
                title: machine.nameIn(context),
                subtitle: words.lendingToEvery(machine.kind.programName ?? ''),
              )
            : _Head(machine: machine, agentId: widget.agentId),
      ),
      SliverToBoxAdapter(child: LendingObstacle(machine)),
      if (waiting.isNotEmpty)
        SliverList.list(
          children: [
            for (final (index, open) in waiting.indexed)
              Padding(
                padding: EdgeInsets.fromLTRB(margin, FcSpace.x2, margin, 0),
                child: LendCard(open, index: index + 1, count: waiting.length),
              ),
          ],
        ),
      if (!isLent)
        SliverToBoxAdapter(
          child: FcSection(
            footer: words.lendingNotLent(machine.nameIn(context)),
            children: [
              FcButtonRow(
                label: words.lendingLendTo(machine.nameIn(context)),
                icon: FcIcon.unlock,
                busy: isBusy('lend'),
                onPressed: () =>
                    unawaited(act(() => book.lend(machine.id), key: 'lend')),
              ),
            ],
          ),
        )
      else ...[
        FcSliverSection(
          footer:
              '${words.lendingToUsesNote}\n'
              '${words.lendingLacks(machine.kind)}',
          itemCount: abilities.length,
          itemBuilder: (context, index) {
            final ability = abilities[index];
            final access = rules[ability];
            final permission = phone.permission(ability);
            final isBlocked =
                !machine.kind.isOffFor(ability, access) &&
                permission == PermissionState.denied;
            return FcRow(
              icon: ability.icon,
              title: words.ability(ability),
              subtitle: isBlocked ? words.lendingSystemBlocks : null,
              subtitleTone: isBlocked ? FcTone.needsYou : null,
              value: _value(words, machine.kind, ability, access),
              onTap: () => unawaited(
                showAbilitySheet(
                  context,
                  borrower: borrower,
                  kind: machine.kind,
                  ability: ability,
                  who: who,
                ),
              ),
              disclosure: true,
            );
          },
        ),
        if (!allowsTheSame(rules, standardFor(book, borrower)))
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcButtonRow(
                  label: words.lendingReset,
                  icon: FcIcon.undo,
                  busy: isBusy('reset'),
                  onPressed: () => unawaited(_reset(borrower)),
                ),
              ],
            ),
          ),
      ],
      SliverToBoxAdapter(
        child: RecentHistory(
          key: ValueKey(borrower),
          borrower: borrower,
          history: lending.history,
        ),
      ),
      const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
    ];
  }

  String _value(
    Words words,
    MachineKind kind,
    PhoneAbility ability,
    AbilityAccess access,
  ) {
    if (kind.canLook(ability) && kind.canChange(ability)) {
      return access.look == access.change
          ? words.access(access.look)
          : words.lendingLookAndChange(
              words.access(access.look),
              words.access(access.change),
            );
    }
    return words.access(kind.canLook(ability) ? access.look : access.change);
  }
}

class _Head extends StatelessWidget {
  const _Head({required this.machine, required this.agentId});

  final Machine machine;
  final String agentId;

  @override
  Widget build(BuildContext context) {
    final agent =
        machine.agents.all
            .watch(context)
            .where((agent) => agent.id == agentId)
            .firstOrNull ??
        // The machine lists it no longer. What was decided about it stays.
        AgentSummary(machineId: machine.id, id: agentId, name: agentId);
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, FcSpace.x1),
      child: Column(
        children: [
          OrbOf(agent, size: FcSpace.x12 + FcSpace.x6),
          const SizedBox(height: FcSpace.x3),
          Semantics(
            header: true,
            child: WholeWords(
              agent.name,
              style: context.type.title.copyWith(color: context.colors.text),
              textAlign: TextAlign.center,
            ),
          ),
          WholeWords(
            machine.nameIn(context),
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
