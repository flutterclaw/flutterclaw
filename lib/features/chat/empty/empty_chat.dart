import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart' show AgentDocument;
import '../../../words/words.dart';
import '../chat_acts.dart';
import '../composer/strips.dart' show modelNameOf, modelOf;
import 'first_words.dart';
import 'ideas.dart';

/// A chat before its first message: who will answer, and what could be asked.
class EmptyChat extends ConsumerStatefulWidget {
  const EmptyChat({required this.acts, required this.onBegun, super.key});

  final ChatActs acts;

  /// The agent has the first word, and says it in the chat with this id.
  final ValueChanged<String> onBegun;

  @override
  ConsumerState<EmptyChat> createState() => _EmptyChatState();
}

class _EmptyChatState extends ConsumerState<EmptyChat> {
  /// Tools of the agent. Null when nobody knows.
  Set<String>? _tools;

  /// Whether something about the user is in the memory of the agent, as far as
  /// that can be told.
  bool _knowsUser = true;
  late var _isReady = widget.acts.machine.kind != MachineKind.phone;

  late final FirstWords _first;

  @override
  void initState() {
    super.initState();
    final phone = ref.read(thisPhoneProvider);
    _first = FirstWords(
      agents: phone.agents,
      calls: phone.voiceCalls,
      acts: widget.acts,
      onBegun: (chatId) => widget.onBegun(chatId),
    );
    if (!_isReady) unawaited(_askForTools());
  }

  @override
  void dispose() {
    _first.close();
    super.dispose();
  }

  Future<void> _askForTools() async {
    final agentId = widget.acts.handle.details.value.agent.id;
    final agents = ref.read(thisPhoneProvider).agents;
    Set<String>? names;
    var knowsUser = true;
    try {
      final (all, about) =
          await Future(
            () async => (
              await agents.tools(agentId),
              await agents.memories(agentId, AgentDocument.user),
            ),
          )
          // The greeting does not wait for a phone that is still starting.
          .timeout(const Duration(milliseconds: 400));
      names = {
        for (final tool in all.tools)
          if (tool.isEnabled && tool.isAvailable) tool.descriptor.name,
      };
      knowsUser = about.entries.isNotEmpty;
    } on Trouble {
      names = null;
    } on TimeoutException {
      names = null;
    }
    if (!mounted) return;
    setState(() {
      _tools = names;
      _knowsUser = knowsUser;
      _isReady = true;
    });
  }

  /// Puts [text] before what is written already, if it is the beginning of a
  /// sentence. Nothing that was written gets lost.
  void _begin(String text) {
    final controller = widget.acts.desk.controller;
    final written = controller.text.text;
    controller
      ..draft = FcDraft(
        text: written.trim().isEmpty
            ? text
            : text.endsWith(' ') && !written.startsWith(text)
            ? '$text$written'
            : written,
        attachments: controller.attachments,
      )
      ..focus();
  }

  Future<void> _with(
    Future<List<ChatFile>> Function() pick, [
    String text = '',
  ]) => attempt(context, () async {
    final files = await pick();
    if (files.isEmpty || !mounted) return;
    widget.acts.desk.addFiles(files);
    _begin(text);
  });

  FcSuggestion _suggestion(Words words, Idea idea, String agent) {
    final outside = ref.read(outsideProvider);
    void say(String text) => widget.acts.send(ChatMessage(text: text));
    return switch (idea) {
      Idea.meet => FcSuggestion(
        label: words.chatIdeaMeet,
        detail: words.chatIdeaMeetMore(agent),
        icon: FcIcon.profile,
        onTap: () => say(words.chatIdeaMeetSaid),
      ),
      Idea.day => FcSuggestion(
        label: words.chatIdeaDay,
        detail: words.chatIdeaDayMore,
        icon: FcIcon.calendar,
        onTap: () => say(words.chatIdeaDaySaid),
      ),
      Idea.photo => FcSuggestion(
        label: words.chatIdeaPhoto,
        detail: words.chatIdeaPhotoMore,
        icon: FcIcon.photos,
        onTap: () => _with(() => outside.pickPhotos(chat: widget.acts.chat)),
      ),
      Idea.search => FcSuggestion(
        label: words.chatIdeaSearch,
        detail: words.chatIdeaSearchMore,
        icon: FcIcon.search,
        onTap: () => _begin(words.chatIdeaSearchSaid),
      ),
      Idea.remind => FcSuggestion(
        label: words.chatIdeaRemind,
        detail: words.chatIdeaRemindMore,
        icon: FcIcon.routines,
        onTap: () => _begin(words.chatIdeaRemindSaid),
      ),
      Idea.file => FcSuggestion(
        label: words.chatIdeaFile,
        detail: words.chatIdeaFileMore,
        icon: FcIcon.document,
        onTap: () => _with(outside.pickFiles, words.chatIdeaFileSaid),
      ),
      Idea.write => FcSuggestion(
        label: words.chatIdeaWrite,
        detail: words.chatIdeaWriteMore,
        icon: FcIcon.edit,
        onTap: () => _begin(words.chatIdeaWriteSaid),
      ),
      Idea.can => FcSuggestion(
        label: words.chatIdeaCan,
        detail: words.chatIdeaCanMore(agent),
        icon: FcIcon.help,
        onTap: () => say(words.chatIdeaCanSaid),
      ),
    };
  }

  /// How the first conversation with [agent] goes, when it can be a call.
  Widget _choice(Words words, AgentSummary agent) => FcChatEmpty(
    emoji: agent.emoji,
    greeting: words.chatFirstAsk,
    detail: words.chatFirstAskMore(agent.name),
    suggestions: [
      FcSuggestion(
        label: words.chatFirstWrite,
        detail: words.chatFirstWriteMore(agent.name),
        icon: FcIcon.edit,
        onTap: () => unawaited(_first.begin()),
      ),
      FcSuggestion(
        label: words.chatFirstTalk,
        detail: words.chatFirstTalkMore,
        icon: FcIcon.talk,
        onTap: () => context.cover(TalkCover(widget.acts.chat)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    // It may be ready only after the page has come.
    opacity: _isReady ? 1 : 0,
    duration: context.fc.motion.duration(FcMove.fade),
    child: _isReady ? _content(context) : const SizedBox.expand(),
  );

  Widget _content(BuildContext context) {
    final words = context.words;
    final ChatActs(:machine, :handle) = widget.acts;
    final details = handle.details.watch(context);
    final agent = details.agent;
    final menu = machine.models.menu.watch(context);
    final model = modelOf(menu, details);
    final modelName = modelNameOf(menu, details);
    final first = _first.step.watch(context);

    if (first == FirstStep.choosing) return _choice(words, agent);
    final isBeginning = first == FirstStep.beginning;

    return FcChatEmpty(
      emoji: agent.emoji,
      greeting: words.chatGreeting(partOfDay(ref.watch(nowProvider)())),
      // Which model answers means nothing to somebody who is new here.
      detail: isBeginning
          ? words.chatFirstAskMore(agent.name)
          : modelName == null
          ? agent.description
          : machine.kind == MachineKind.phone
          ? words.chatAnswersWith(agent.name, modelName)
          : words.chatAnswersWithOn(
              agent.name,
              machine.nameWithin(context),
              modelName,
            ),
      onDetail:
          !isBeginning &&
              modelName != null &&
              machine.info.watch(context).can(Ability.chooseModel)
          ? widget.acts.chooseModel
          : null,
      state: isBeginning ? OrbState.working : OrbState.idle,
      suggestions: [
        if (first == FirstStep.none)
          for (final idea in ideasFor(
            info: machine.info.watch(context),
            tools: _tools,
            seesImages: model?.seesImages,
            knowsUser: _knowsUser,
          ))
            _suggestion(words, idea, agent.name),
      ],
    );
  }
}
