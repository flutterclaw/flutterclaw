import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/link_strip.dart';
import '../../app/parts/model_sheet.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../chats/chat_deeds.dart';
import 'change_model.dart';
import 'composer/strips.dart' show modelNameOf;
import 'details/chat_files.dart';
import 'details/room.dart';
import 'views/links.dart';
import 'views/not_there.dart';
import 'views/origin_words.dart';

/// About one chat. Next to it in large windows, a page elsewhere.
class ChatDetailsPage extends ConsumerStatefulWidget {
  const ChatDetailsPage({required this.chat, super.key});

  final ChatRef chat;

  @override
  ConsumerState<ChatDetailsPage> createState() => _ChatDetailsPageState();
}

class _ChatDetailsPageState extends ConsumerState<ChatDetailsPage>
    with Acting<ChatDetailsPage> {
  ChatHandle? _handle;
  Machine? _machine;

  ChatRef get _chat => widget.chat;

  @override
  void didUpdateWidget(ChatDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != _chat && _handle?.details.value.ref != _chat) {
      _handle?.close();
      _handle = null;
    }
  }

  @override
  void dispose() {
    _handle?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.id == _chat.machineId)
        .firstOrNull;
    if (machine == null) {
      return FcPage(
        title: words.chatAboutChat,
        grouped: true,
        child: const MachineGone(),
      );
    }
    if (machine != _machine) {
      // It has another address now, and its old connection is closed.
      _handle?.close();
      _handle = null;
      _machine = machine;
    }
    final handle = _handle ??= machine.openChat(_chat.agentId, _chat.chatId);
    final timeline = handle.timeline.watch(context);
    if (timeline.state == TimelineState.gone) {
      return FcPage(
        title: words.chatAboutChat,
        grouped: true,
        child: ChatGone(machine: machine),
      );
    }
    final details = handle.details.watch(context);
    final info = machine.info.watch(context);
    final known = details.summary;
    final summary = known ?? ChatSummary(ref: _chat, title: details.title);
    return AgentTint(
      hue: hueOf(
        context,
        ref,
        machineId: _chat.machineId,
        agentId: _chat.agentId,
      ),
      child: FcPage(
        title: words.chatAboutChat,
        subtitle: linkSubtitle(context, ref, machine),
        grouped: true,
        slivers: [
          SliverList.list(
            children: [
              _name(summary, details, info),
              _agent(machine, handle, details, info),
              if (details.contextUsed != null)
                Room(
                  details,
                  isBusy: isBusy('compact'),
                  onSummarize: info.can(Ability.compact) && !details.isReadOnly
                      ? () => act(
                          handle.compact,
                          key: 'compact',
                          done: words.chatSummarized,
                        )
                      : null,
                ),
              ChatFiles(
                timeline: timeline,
                onLink: (address) => followLink(
                  context,
                  ref,
                  address,
                  machine: machine,
                  agentId: _chat.agentId,
                ),
              ),
              if (known != null) _facts(known),
              _deeds(machine, summary, info),
            ],
          ),
          const SliverSafeArea(
            top: false,
            sliver: SliverToBoxAdapter(child: SizedBox(height: FcSpace.x6)),
          ),
        ],
      ),
    );
  }

  Widget _name(ChatSummary summary, ChatDetails details, MachineInfo info) {
    final words = context.words;
    final title = details.title ?? summary.title;
    final canRename = info.can(Ability.renameChat);
    return FcSection(
      children: [
        FcRow(
          title: title == null || title.trim().isEmpty
              ? chatTitle(words, summary)
              : title,
          icon: FcIcon.message,
          maxTitleLines: 3,
          trailing: canRename
              ? FcIconView(
                  FcIcon.edit,
                  size: symbolSize(context, 18),
                  color: context.colors.textTertiary,
                  label: words.appRename,
                )
              : null,
          disclosure: false,
          onTap: canRename
              ? () => ChatDeeds(
                  context,
                  ref,
                ).rename(ChatSummary(ref: _chat, title: title))
              : null,
        ),
      ],
    );
  }

  Widget _agent(
    Machine machine,
    ChatHandle handle,
    ChatDetails details,
    MachineInfo info,
  ) {
    final words = context.words;
    final canChoose = info.can(Ability.chooseModel) && !details.isReadOnly;
    final effort = details.effort;
    void choose() => unawaited(
      showModelSheet(
        context,
        machine: machine,
        agentId: _chat.agentId,
        modelId: details.modelId,
        provider: details.modelProvider,
        effort: effort,
        machineAsks: asksFirst(machine),
        onModel: (model) =>
            act(() => changeModel(context, handle, model), key: 'model'),
        onEffort: info.can(Ability.chooseEffort)
            ? (effort) => act(() => handle.setEffort(effort), key: 'model')
            : null,
      ),
    );
    return FcSection(
      children: [
        FcRow(
          title: details.agent.name,
          subtitle: machine.nameIn(context),
          leading: OrbOf(details.agent, size: 36),
          onTap: () => context.open(AgentSpot(machine.id, _chat.agentId)),
        ),
        FcRow(
          title: words.chatModel,
          icon: FcIcon.model,
          value:
              modelNameOf(machine.models.menu.watch(context), details) ??
              words.chatModelUsual,
          busy: isBusy('model'),
          onTap: canChoose ? choose : null,
        ),
        if (effort != null && effort.isNotEmpty)
          FcRow(
            title: words.chatThinkingLevel,
            icon: FcIcon.memory,
            value: words.effort(effort),
            onTap: canChoose && info.can(Ability.chooseEffort) ? choose : null,
          ),
      ],
    );
  }

  Widget _facts(ChatSummary summary) {
    final words = context.words;
    final channel = summary.channel;
    return FcSection(
      children: [
        FcRow(
          title: words.chatOrigin,
          icon: summary.origin.icon,
          value: channel == null
              ? words.origin(summary.origin)
              : originName(channel),
        ),
        if (summary.lastActiveAt case final at?)
          FcRow(
            title: words.chatLastActive,
            icon: FcIcon.history,
            value: When.of(context).full(at),
          ),
      ],
    );
  }

  Widget _deeds(Machine machine, ChatSummary summary, MachineInfo info) {
    final words = context.words;
    final deeds = ChatDeeds(context, ref);
    final rows = [
      if (info.can(Ability.pinChat) && !summary.isArchived)
        FcButtonRow(
          label: summary.isPinned ? words.chatsUnpin : words.chatsPin,
          icon: summary.isPinned ? FcIcon.unpin : FcIcon.pin,
          onPressed: () => act(
            () => machine.setPinned(_chat, pinned: !summary.isPinned),
            key: 'pin',
          ),
        ),
      if (info.can(Ability.export))
        FcButtonRow(
          label: words.chatShare,
          icon: FcIcon.share,
          busy: isBusy('share'),
          onPressed: () => act(_share, key: 'share'),
        ),
      if (info.can(Ability.export))
        FcButtonRow(
          label: words.chatShareWork,
          icon: FcIcon.document,
          busy: isBusy('share work'),
          onPressed: () => act(() => _share(withWork: true), key: 'share work'),
        ),
      if (info.can(Ability.archiveChat))
        FcButtonRow(
          label: summary.isArchived ? words.chatsUnarchive : words.chatsArchive,
          icon: summary.isArchived ? FcIcon.unarchive : FcIcon.archive,
          onPressed: () =>
              deeds.setArchived(summary, archived: !summary.isArchived),
        ),
      if (info.can(Ability.deleteChat))
        FcButtonRow(
          label: words.appDelete,
          icon: FcIcon.delete,
          destructive: true,
          onPressed: () => deeds.delete(summary),
        ),
    ];
    return rows.isEmpty ? const SizedBox.shrink() : FcSection(children: rows);
  }

  Future<void> _share({bool withWork = false}) async {
    final outside = ref.read(outsideProvider);
    final export = await ref
        .read(fleetProvider)
        .find(_chat.machineId)
        ?.export(_chat, withWork: withWork);
    if (export == null || !mounted) return;
    await outside.share(files: [ExportedChat(_chat, export)], from: context);
  }
}
