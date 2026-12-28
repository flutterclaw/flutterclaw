import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/link_strip.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/agent_chats.dart';
import 'parts/agent_now.dart';
import 'parts/agent_rows.dart';
import 'parts/changes.dart';
import 'parts/edit_agent_sheet.dart';
import 'parts/known_agent.dart';
import 'parts/large_text.dart';

/// One agent.
class AgentPage extends StatelessWidget {
  const AgentPage({required this.machineId, required this.agentId, super.key});

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent(
    machineId: machineId,
    agentId: agentId,
    builder: (context, agent) => _AgentView(agent),
  );
}

class _AgentView extends ConsumerStatefulWidget {
  const _AgentView(this.agent);

  final KnownAgent agent;

  @override
  ConsumerState<_AgentView> createState() => _AgentViewState();
}

class _AgentViewState extends ConsumerState<_AgentView> with Acting {
  late final ChatFeed _chats = widget.agent.machine.chats(
    ChatFilter(agentId: widget.agent.id),
  );
  final _scroll = ScrollController();
  final _portraitKey = GlobalKey();
  final _nameKey = GlobalKey();
  bool _isNameGone = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _chats.close();
    super.dispose();
  }

  /// The bar says the name as soon as the page does not.
  void _onScroll() {
    final name = _nameKey.currentContext?.findRenderObject();
    final page = _portraitKey.currentContext?.findRenderObject();
    if (name is! RenderBox || page == null) return;
    final end = name.localToGlobal(Offset(0, name.size.height), ancestor: page);
    final isGone = _scroll.offset > end.dy;
    if (isGone != _isNameGone) setState(() => _isNameGone = isGone);
  }

  Future<void> _makeDefault() => act(
    () => widget.agent.home!.change(
      widget.agent.id,
      (agent) => agent.copyWith(isDefault: true),
    ),
    done: context.words.agentsIsDefault(widget.agent.name),
  );

  Future<void> _duplicate() async {
    final KnownAgent(:name, :profile, :home) = widget.agent;
    final title = context.words.agentsCopyOf(name);
    AgentProfile? copy;
    await act(() async {
      final soul = await home!.readDocument(profile!.id, AgentDocument.soul);
      copy = await home.create(
        AgentDraft(
          name: title,
          emoji: profile.emoji,
          description: profile.description,
          soul: soul.trim().isEmpty ? null : soul,
          model: profile.model,
          copyFrom: profile.id,
        ),
      );
    });
    if (copy case final copy? when mounted) {
      AppNavigator.of(context)
          .go(Destination.agents, [AgentSpot(widget.agent.machineId, copy.id)]);
    }
  }

  Future<void> _delete() async {
    final KnownAgent(:id, :name, :home) = widget.agent;
    final words = context.words;
    final heir = home!.heirOf(id);
    final isSure = await showFcConfirm(
      context,
      title: words.agentsDeleteTitle(name),
      message: heir == null
          ? words.agentsDeleteMore
          : words.agentsDeleteDefault(heir.name),
      confirm: words.appDelete,
      destructive: true,
    );
    if (!isSure || !mounted) return;
    final phone = ref.read(thisPhoneProvider);
    final after = lastingContext(context);
    final leave = context.leave;
    String? trashId;
    if (!await act(() async => trashId = await home.delete(id))) return;
    // The page may be gone by itself, because its agent is.
    if (after.mounted) {
      leave();
      offerUndelete(
        after,
        phone,
        trashId: trashId,
        text: words.agentsDeleted(name),
        // It comes back as one of many.
        onBack: heir == null
            ? null
            : () => home.change(id, (agent) => agent.copyWith(isDefault: true)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final agent = widget.agent;
    final isAlone = ref.watch(fleetProvider).machines.watch(context).length < 2;
    final others = agent.home?.all.watch(context).length ?? 0;
    return AgentTint(
      hue: hueOf(context, ref, machineId: agent.machineId, agentId: agent.id),
      child: FcPage(
        title: _isNameGone ? agent.name : '',
        grouped: true,
        controller: _scroll,
        onRefresh: _chats.refresh,
        items: [
          if (agent case KnownAgent(:final profile?, :final home?)) ...[
            FcBarItem(
              id: 'edit',
              label: words.appEdit,
              icon: FcIcon.edit,
              showLabel: context.fc.isApple,
              onPressed: () => showEditAgentSheet(context, (
                agent: agent,
                profile: profile,
                home: home,
              )),
            ),
            FcBarItem(
              id: 'more',
              label: words.appMore,
              icon: FcIcon.more,
              menu: [
                if (!profile.isDefault)
                  FcAction(
                    label: words.agentsMakeDefault,
                    icon: FcIcon.check,
                    onSelected: _makeDefault,
                  ),
                FcAction(
                  label: words.agentsDuplicate,
                  icon: FcIcon.duplicate,
                  onSelected: _duplicate,
                ),
                if (others > 1)
                  FcAction(
                    label: words.appDelete,
                    icon: FcIcon.delete,
                    destructive: true,
                    section: 1,
                    onSelected: _delete,
                  ),
              ],
            ),
          ] else
            FcBarItem(
              id: 'color',
              label: words.agentsColor,
              icon: FcIcon.appearance,
              onPressed: () => showHueSheet(context, agent),
            ),
        ],
        slivers: [
          SliverToBoxAdapter(
            child: _Portrait(
              key: _portraitKey,
              agent: agent,
              chats: _chats,
              nameKey: _nameKey,
              where: isAlone
                  ? null
                  : linkSubtitle(
                      context,
                      ref,
                      agent.machine,
                      usually: agent.machine.nameIn(context),
                    ),
            ),
          ),
          AgentChats(agent: agent, feed: _chats),
          AgentRoutines(agent),
          if (agent case KnownAgent(:final profile?, :final home?))
            OwnAgentRows((agent: agent, profile: profile, home: home))
          else
            OtherAgentRows(agent),
        ],
      ),
    );
  }
}

/// The agent as somebody you know: its face, its name, what it is for.
class _Portrait extends ConsumerWidget {
  const _Portrait({
    required this.agent,
    required this.chats,
    required this.nameKey,
    required this.where,
    super.key,
  });

  static const double _orb = 120;

  final KnownAgent agent;
  final ChatFeed chats;
  final Key nameKey;

  /// The machine, or what is wrong with it. Null when there is only one.
  final String? where;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final fc = context.fc;
    final asks = agent.machine.asks.watch(context);
    final isReachable = switch (agent.machine.link.watch(context)) {
      LinkUp() || LinkResting() || LinkConnecting() => true,
      _ => false,
    };
    final quiet = fc.type.callout.copyWith(color: fc.colors.textSecondary);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: FcWidth.of(context).margin),
      child: Column(
        children: [
          // Room for the glow of an agent at work.
          const SizedBox(height: FcSpace.x6),
          LiveBuilder(
            live: chats.state,
            select: (state) => AgentNow.of(
              machineId: agent.machineId,
              agentId: agent.id,
              chats: state.chats,
              asks: asks,
              isReachable: isReachable,
            ).orb,
            builder: (context, state) =>
                OrbOf(agent.summary, size: _orb, state: state),
          ),
          const SizedBox(height: FcSpace.x4),
          Semantics(
            header: true,
            child: NaturalText(
              agent.name,
              key: nameKey,
              textAlign: TextAlign.center,
              maxLines: linesFor(context, 3),
              style: fc.type.largeTitle,
            ),
          ),
          if (agent.description case final description?) ...[
            const SizedBox(height: FcSpace.x1),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: NaturalText(
                description,
                textAlign: TextAlign.center,
                style: fc.type.body.copyWith(color: fc.colors.textSecondary),
              ),
            ),
          ],
          if (_facts(words) case final facts when facts.isNotEmpty) ...[
            const SizedBox(height: FcSpace.x2),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: FcSpace.x4,
              runSpacing: FcSpace.x1,
              children: [
                for (final (icon, text) in facts)
                  Text.rich(
                    textAlign: TextAlign.center,
                    TextSpan(
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              end: FcSpace.x1,
                            ),
                            child: FcIconView(
                              icon,
                              size: 16,
                              color: fc.colors.textSecondary,
                            ),
                          ),
                        ),
                        TextSpan(text: text),
                      ],
                    ),
                    style: quiet,
                  ),
              ],
            ),
          ],
          const SizedBox(height: FcSpace.x5),
          FcButton(
            label: words.appNewChat,
            icon: FcIcon.newChat,
            size: FcButtonSize.large,
            tint: AgentTint.of(context),
            onPressed: () => startChat(context, ref, agent: agent.summary),
          ),
        ],
      ),
    );
  }

  List<(FcIcon, String)> _facts(Words words) => [
    if (where case final where?) (agent.machine.kind.icon, where),
    if (agent.summary.isDefault && (agent.home?.all.value.length ?? 0) > 1)
      (FcIcon.check, words.agentsDefault),
  ];
}
