import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/named_button.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'hub_account.dart';
import 'parts/revisions.dart';
import 'parts/skill_needs.dart';
import 'parts/skill_shelf.dart';

/// Skills from the internet for an agent of this phone.
class FindSkills extends ConsumerStatefulWidget {
  const FindSkills({required this.agentId, super.key});

  final String agentId;

  @override
  ConsumerState<FindSkills> createState() => _FindSkillsState();
}

class _FindSkillsState extends ConsumerState<FindSkills> with Acting {
  /// So that not every letter is a question to a server.
  static const Duration _pause = Duration(milliseconds: 400);

  final _search = TextEditingController();
  Timer? _timer;

  /// What the results are for. Empty for what others like at the moment.
  String _query = '';

  /// What was installed here, by its reference. The skills of the agent are read
  /// again only a moment later, and a skill may call itself otherwise than the
  /// list does.
  final _got = <String, SkillInfo>{};

  PhoneAgents get _home => ref.read(thisPhoneProvider).agents;

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _look(String text, {bool atOnce = false}) {
    _timer?.cancel();
    void look() {
      final query = text.trim();
      if (query != _query) setState(() => _query = query);
    }

    if (atOnce) return look();
    _timer = Timer(_pause, look);
  }

  Future<void> _install(SkillListing listing) async {
    // A second tap before the button has changed.
    if (_got.containsKey(listing.reference)) return;
    final words = context.words;
    final revisions = ref.read(agentRevisions);
    SkillInfo? installed;
    await act(
      () async => installed = await _home.installSkill(widget.agentId, listing),
      key: listing.reference,
      say: words.skillTrouble,
    );
    revisions.touch(widget.agentId);
    if (installed case final skill? when mounted) {
      setState(() => _got[listing.reference] = skill);
      final title = readableName(skill.name);
      if (Skill.here(skill).needsLook) {
        showFcNotice(
          context,
          words.agentsSkillGotLook(title),
          icon: FcIcon.warning,
          action: words.agentsSkillLook,
          onAction: () => _open(skill.name),
        );
      } else {
        FcHaptics.finished();
      }
    }
  }

  /// The list has names for people, so a skill is known by where it came from.
  SkillInfo? _installed(List<SkillInfo> own, SkillListing listing) {
    final reference = listing.reference.toLowerCase();
    return _got[listing.reference] ??
        own
            .where((skill) => skill.reference?.toLowerCase() == reference)
            .firstOrNull ??
        own.where((skill) => skill.name == listing.name).firstOrNull;
  }

  void _open(String skillId) {
    if (!mounted) return;
    final phone = ref
        .read(fleetProvider)
        .machines
        .value
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    if (phone == null) return;
    AppNavigator.of(context)
      ..uncover()
      ..go(Destination.agents, [
        AgentSpot(phone.id, widget.agentId),
        SkillsSpot(phone.id, widget.agentId),
        SkillSpot(phone.id, widget.agentId, skillId),
      ]);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final revisions = ref.watch(agentRevisions);
    final agent = ref
        .watch(thisPhoneProvider)
        .agents
        .all
        .watch(context)
        .where((agent) => agent.id == widget.agentId)
        .firstOrNull;
    return FcPage(
      title: words.agentsSkillsFind,
      grouped: true,
      items: [
        FcBarItem(
          id: 'account',
          label: words.agentsHub,
          icon: FcIcon.profile,
          onPressed: () => unawaited(showHubAccount(context)),
        ),
      ],
      search: FcPageSearch(
        controller: _search,
        hint: words.agentsSkillsFindHint,
        onChanged: _look,
        onSubmitted: (text) => _look(text, atOnce: true),
      ),
      slivers: [
        ListenableBuilder(
          listenable: revisions,
          builder: (context, _) => Loaded<List<SkillInfo>>.sliver(
            load: () => _home.skills(widget.agentId),
            about: revisions.of(widget.agentId),
            waiting: const FcSkeleton.rows(8, leading: false),
            builder: (context, own, _) => Loaded<List<SkillListing>>.sliver(
              // Old results would look like an answer to the new question.
              key: ValueKey(_query),
              load: () => _home.findSkills(_query),
              say: words.skillTrouble,
              waiting: const FcSkeleton.rows(8, leading: false),
              builder: (context, found, _) => found.isEmpty
                  ? SliverFillRemaining(
                      hasScrollBody: false,
                      child: FcEmpty(
                        icon: FcIcon.search,
                        title: words.agentsSkillsFindNone(_query),
                        text: words.agentsSkillsFindNoneMore,
                      ),
                    )
                  : FcSliverSection(
                      header: _query.isEmpty ? words.agentsSkillsPopular : null,
                      footer: words.agentsSkillsFindMore(agent?.name ?? ''),
                      itemCount: found.length,
                      itemBuilder: (context, index) => _Found(
                        key: ValueKey(found[index].reference),
                        listing: found[index],
                        installed: _installed(own, found[index]),
                        isFresh: _got.containsKey(found[index].reference),
                        isBusy: isBusy(found[index].reference),
                        onInstall: () => _install(found[index]),
                        onOpen: _open,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Something others have made. All of its texts are theirs.
class _Found extends StatelessWidget {
  const _Found({
    required this.listing,
    required this.installed,
    required this.isFresh,
    required this.isBusy,
    required this.onInstall,
    required this.onOpen,
    super.key,
  });

  final SkillListing listing;

  /// The skill of the agent that came from there, or has the same name.
  final SkillInfo? installed;

  /// It was installed a moment ago, so there is nothing newer, whatever version it
  /// gives itself.
  final bool isFresh;
  final bool isBusy;
  final VoidCallback onInstall;
  final ValueChanged<String> onOpen;

  bool get _isNewer =>
      !isFresh &&
      installed?.origin == 'hub' &&
      listing.version.isNotEmpty &&
      installed!.version.isNotEmpty &&
      installed!.version != listing.version;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    final facts = [
      if (listing.author.isNotEmpty) words.agentsSkillBy(listing.author),
      if (listing.installCount case final count?)
        words.agentsSkillInstalls(count, words.number(count)),
    ].join(' · ');
    final title = readableName(listing.name);
    final (label, action) = switch (installed) {
      null => (words.agentsSkillGet, onInstall),
      _ when _isNewer => (words.agentsSkillUpdate, onInstall),
      final skill => (words.agentsSkillOpen, () => onOpen(skill.name)),
    };
    final about = MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x1,
        children: [
          NaturalText(title, style: context.type.body),
          if (listing.description.isNotEmpty)
            NaturalText(
              listing.description,
              maxLines: linesFor(context, 3),
              style: context.type.callout.copyWith(color: colors.textSecondary),
            ),
          if (facts.isNotEmpty || listing.isVerified)
            Row(
              spacing: FcSpace.x1,
              children: [
                if (listing.isVerified)
                  FcIconView(
                    FcIcon.check,
                    size: symbolSize(context, 14),
                    color: colors.accent,
                    label: words.agentsSkillVerified,
                  ),
                Flexible(
                  child: NaturalText.label(
                    facts,
                    style: context.type.footnote.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
    final button = NamedButton(
      about: title,
      child: FcButton(
        label: label,
        kind: FcButtonKind.secondary,
        size: FcButtonSize.small,
        busy: isBusy,
        onPressed: action,
      ),
    );
    return FcRowSurface(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
        child: hasLargeText(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: FcSpace.x2,
                children: [about, button],
              )
            : Row(
                spacing: FcSpace.x3,
                children: [
                  Expanded(child: about),
                  button,
                ],
              ),
      ),
    );
  }
}
