import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/link_strip.dart';

import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart' show AgentWanted;
import '../../words/words.dart';
import 'chat_menus.dart';
import 'chat_sounds.dart';
import 'composer/chat_composer.dart';
import 'empty/empty_chat.dart';
import 'lines/presence.dart';
import 'open_chat.dart';
import 'views/conversation.dart';
import 'views/file_look.dart';
import 'views/not_there.dart';

import 'views/read_only_bar.dart';

/// A chat with an agent.
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({required this.chat, this.isToWrite = false, super.key});

  final ChatRef chat;

  /// Whether the user came here to write, and the keyboard comes with the page.
  final bool isToWrite;

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  OpenChat? _open;
  StreamSubscription<ChatDetails>? _details;
  StreamSubscription<MachineInfo>? _info;
  StreamSubscription<AgentWanted>? _wanted;
  AppNavigator? _navigator;

  /// The chat in which an agent has begun to speak that nobody had asked. It
  /// takes the place of the empty one.
  ChatRef? _begun;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onStateChange: (_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final navigator = AppNavigator.of(context);
    if (navigator == _navigator) return;
    _navigator?.removeListener(_look);
    _navigator = navigator..addListener(_look);
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final open = _open;
    if (open == null || widget.chat == oldWidget.chat) return;
    // The first message gave the chat its name. Everything stays as it is.
    if (open.handle.details.value.ref == widget.chat) return;
    // Another agent is to answer, or a talk is written down elsewhere. What the
    // user has begun to write goes along.
    final desk = open.acts.desk;
    final isSameTalk = widget.chat == _begun;
    final written = oldWidget.chat.isUnborn ? desk.message : null;
    final message =
        widget.chat.isUnborn || isSameTalk || !(written?.isEmpty ?? true)
        ? written
        : null;
    final isWriting = isSameTalk && desk.controller.focusNode.hasFocus;
    if (isSameTalk) {
      desk.flush();
      open.handle.saveDraft(const ChatMessage());
    }
    _close(open);
    _begin(
      open.acts.machine.id == widget.chat.machineId
          ? open.acts.machine
          : ref.read(fleetProvider).find(widget.chat.machineId),
      message,
    );
    if (isWriting) _open?.acts.desk.controller.focus();
  }

  @override
  void dispose() {
    _life.dispose();
    _navigator?.removeListener(_look);
    if (_open case final open?) _close(open);
    super.dispose();
  }

  void _begin(Machine? machine, [ChatMessage? message]) {
    if (machine == null) return;
    final sounds = ChatSounds(context, ref);
    final open = _open = OpenChat(
      widget.chat,
      machine: machine,
      now: ref.read(nowProvider)(),
      look: (file) => _lookOf(machine, file, sounds),
      sounds: sounds,
      message: message,
      onTouched: _onTouched,
      page: context,
      ref: ref,
    );
    _details = open.handle.details.changes.listen(_onDetails);
    // Another version of the machine may take larger files.
    _info = machine.info.changes.listen((_) => open.acts.desk.lookAgain());
    if (machine.kind == MachineKind.phone) {
      _wanted = ref.read(thisPhoneProvider).agents.wanted.listen(_onWanted);
    }
    // Not while pages are being built: others are told that it is read now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _look();
        _onDetails(open.handle.details.value);
      }
    });
  }

  void _close(OpenChat open) {
    unawaited(_details?.cancel());
    unawaited(_info?.cancel());
    unawaited(_wanted?.cancel());
    _open = null;
    open.close();
  }

  FcAttachment _lookOf(Machine machine, ChatFile file, ChatSounds sounds) {
    final words = context.words;
    final limit = machine.info.value.maxUploadBytes;
    final isTooLarge = limit != null && (file.size ?? 0) > limit;
    return attachmentOf(
      words,
      file,
      sound: sounds.of(file),
      failure: isTooLarge
          ? words.chatTooLarge(machine.nameFor(words), words.bytes(limit))
          : null,
    );
  }

  void _look() {
    final open = _open;
    if (open == null) return;
    final isHere = mounted && _isInFront(open);
    final life = WidgetsBinding.instance.lifecycleState;
    open.look(
      isLookedAt: isHere && (life == null || life == AppLifecycleState.resumed),
      // The user can be busy with the app next to this one and still read here.
      isSeen:
          isHere &&
          switch (life) {
            null ||
            AppLifecycleState.resumed ||
            AppLifecycleState.inactive => true,
            AppLifecycleState.hidden ||
            AppLifecycleState.paused ||
            AppLifecycleState.detached => false,
          },
    );
    // A recording goes on while the screen is off, but not in another chat.
    if (!isHere) open.acts.sounds.leave();
  }

  /// The machine gives a new chat its name, and the place has it before this page
  /// is built with it. Both names mean this page.
  bool _isInFront(OpenChat open) {
    final standing = StandingScope.read(context);
    final place = AppNavigator.of(context).place;
    return isLookedAt(widget.chat, standing, place) ||
        isLookedAt(open.acts.chat, standing, place);
  }

  /// It may have opened by itself beside the list.
  void _onTouched() {
    if (mounted) AppNavigator.of(context).keep(ChatSpot(widget.chat));
  }

  void _onDetails(ChatDetails details) {
    final born = details.ref;
    if (born == null || born == widget.chat || !mounted) return;
    AppNavigator.of(context).rename(ChatSpot(widget.chat), ChatSpot(born));
  }

  /// The user asked this agent for another one. Whoever has left the chat in the
  /// meantime stays where they are.
  void _onWanted(AgentWanted wanted) {
    final open = _open;
    if (!mounted || open == null || !_isInFront(open)) return;
    if (open.handle.details.value.ref?.chatId != wanted.chatId) return;
    final agent = open.acts.machine.agents.all.value
        .where((agent) => agent.id == wanted.agentId)
        .firstOrNull;
    if (agent != null) startChat(context, ref, agent: agent, isToWrite: true);
  }

  /// The agent speaks first, in the chat [chatId]. Unless the user was faster:
  /// then this one is theirs.
  void _onBegun(String chatId) {
    final open = _open;
    if (open == null || !mounted) return;
    if (open.handle.details.value.ref != null ||
        open.handle.timeline.value.items.isNotEmpty) {
      return;
    }
    final ChatRef(:machineId, :agentId) = widget.chat;
    final begun = _begun = ChatRef(
      machineId: machineId,
      agentId: agentId,
      chatId: chatId,
    );
    AppNavigator.of(context).rename(ChatSpot(widget.chat), ChatSpot(begun));
  }

  /// Another agent is to answer in this chat, which nobody has written in yet.
  void _switchTo(AgentSummary agent) {
    ref.read(preferencesProvider).lastAgent.value =
        '${agent.machineId}/${agent.id}';
    AppNavigator.of(context).rename(
      ChatSpot(widget.chat),
      ChatSpot(ChatRef.unborn(machineId: agent.machineId, agentId: agent.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final machines = ref.watch(fleetProvider).machines.watch(context);
    final id = widget.chat.machineId;
    final machine = machines.where((machine) => machine.id == id).firstOrNull;
    if (machine == null) {
      return const FcPage(title: '', child: MachineGone());
    }
    if (_open case final open? when open.acts.machine != machine) {
      // The machine has another address now, and its old connection is closed.
      final desk = open.acts.desk;
      final message = desk.editing.value == null ? desk.message : null;
      _close(open);
      _begin(machine, message);
    }
    if (_open == null) _begin(machine);
    return AgentTint(
      hue: hueOf(context, ref, machineId: id, agentId: widget.chat.agentId),
      child: LiveBuilder(
        // Another chat has nothing in common with this one.
        key: ObjectKey(_open),
        live: _open!.handle.timeline,
        // Every step of the agent changes the timeline, and hardly one of them
        // the bars around it.
        select: (timeline) => (
          state: timeline.state,
          hasItems: timeline.items.isNotEmpty,
          trouble: timeline.trouble,
        ),
        builder: (context, shown) => _OpenChatView(
          open: _open!,
          shown: shown,
          chat: widget.chat,
          isToWrite: widget.isToWrite,
          isOnlyMachine: machines.length == 1,
          onAgent: _switchTo,
          onBegun: _onBegun,
        ),
      ),
    );
  }
}

class _OpenChatView extends ConsumerWidget {
  const _OpenChatView({
    required this.open,
    required this.shown,
    required this.chat,
    required this.isToWrite,
    required this.isOnlyMachine,
    required this.onAgent,
    required this.onBegun,
  });

  final OpenChat open;

  /// What the page itself has to know about the timeline.
  final ({TimelineState state, bool hasItems, Trouble? trouble}) shown;
  final ChatRef chat;
  final bool isToWrite;
  final bool isOnlyMachine;
  final ValueChanged<AgentSummary> onAgent;
  final ValueChanged<String> onBegun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final acts = open.acts;
    final machine = acts.machine;
    final details = open.handle.details.watch(context);
    final (:state, :hasItems, :trouble) = shown;
    final agent = details.agent;
    final isNew = details.ref == null && chat.isUnborn && !hasItems;
    final isGone = state == TimelineState.gone;
    final menus = ChatMenus(context, ref, acts);
    return FcPage(
      title: agent.name,
      subtitle: linkSubtitle(
        context,
        ref,
        machine,
        usually: isOnlyMachine ? null : machine.nameIn(context),
      ),
      // The bars of the system show a picture of it, one for every look of an
      // orb.
      titleLeading: AgentOrb(
        hue: hueOf(context, ref, machineId: machine.id, agentId: agent.id),
        emoji: agent.emoji,
        size: 28,
        state: details.isRunning ? OrbState.working : OrbState.idle,
      ),
      titleMenu: isNew ? menus.agents(onAgent) : const [],
      onTitleTap: isNew || details.ref == null || isGone
          ? null
          : acts.openDetails,
      items: [
        if (!isNew && !FcPanes.isSplit(context))
          FcBarItem(
            id: 'new',
            label: words.appNewChat,
            icon: FcIcon.newChat,
            onPressed: () => startChat(context, ref, agent: agent),
          ),
        if (details.ref != null && !isGone)
          FcBarItem(
            id: 'more',
            label: words.chatMenu,
            icon: FcIcon.more,
            menu: menus.more(details),
          ),
      ],
      bottom: isGone
          ? null
          : details.isReadOnly
          ? ReadOnlyBar(acts: acts)
          : ChatComposer(acts: acts, chat: chat, isToWrite: isToWrite),
      child: isGone
          ? ChatGone(
              machine: machine,
              onNew: () => startChat(context, ref, agent: agent),
            )
          : Conversation(
              acts: acts,
              lines: open.lines,
              texts: open.texts,
              empty: switch (state) {
                TimelineState.loading when !chat.isUnborn =>
                  const ChatOutline(),
                TimelineState.failed => NotLoaded(
                  machine: machine,
                  trouble: trouble,
                  onRetry: open.handle.retry,
                ),
                TimelineState.loading ||
                TimelineState.remembered ||
                TimelineState.current ||
                TimelineState.gone => EmptyChat(acts: acts, onBegun: onBegun),
              },
            ),
    );
  }
}
