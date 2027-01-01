import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/parts/link_strip.dart';
import '../../../app/parts/model_sheet.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/link_mood.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../talk/talk_desk.dart';
import '../chat_acts.dart';
import '../lines/pending.dart';
import '../views/file_look.dart';
import 'audience.dart';
import 'command_book.dart';
import 'dictating.dart';
import 'fullness.dart';
import 'offering_notices.dart';
import 'own_commands.dart';
import 'strips.dart';

/// Where the user writes to the agent, with everything above it that belongs to
/// the next message.
class ChatComposer extends ConsumerStatefulWidget {
  const ChatComposer({
    required this.acts,
    required this.chat,
    this.isToWrite = false,
    super.key,
  });

  final ChatActs acts;
  final ChatRef chat;

  /// Whether the keyboard comes with the page.
  final bool isToWrite;

  @override
  ConsumerState<ChatComposer> createState() => ChatComposerState();
}

class ChatComposerState extends ConsumerState<ChatComposer>
    with
        Dictating<ChatComposer>,
        OfferingNotices<ChatComposer>,
        OwnCommands<ChatComposer> {
  late final _commands = CommandBook(widget.acts.handle.commands);

  @override
  ChatActs get acts => widget.acts;
  ChatActs get _acts => widget.acts;

  /// Whether a picture waits to be sent.
  var _hasPictures = false;

  @override
  FcComposerController get composer => _acts.desk.controller;

  @override
  ValueListenable<bool> get isLookedAt => _acts.isLookedAt;

  @override
  set isDictating(bool value) => _acts.stopsBelow.isDictating = value;

  @override
  void keepSaid(String text) => _acts.giveBack(ChatMessage(text: text));

  @override
  void sendWritten() {
    final draft = composer.draft;
    final cannot = draft.attachments.any((file) => file.failure != null);
    if (_acts.desk.editing.value != null || cannot) return;
    final details = _acts.handle.details.value;
    final canSteer = _acts.can(Ability.steer) && details.messenger == null;
    composer.clear();
    _send(
      draft,
      details.isRunning && !canSteer ? FcSendMode.queue : FcSendMode.now,
    );
  }

  @override
  void initState() {
    super.initState();
    composer.addListener(_onDraft);
    _hasPictures = _acts.desk.files.any((file) => file.isImage);
    if (_hasPictures) _askForModels();
  }

  void _onDraft() {
    final hasPictures = _acts.desk.files.any((file) => file.isImage);
    if (hasPictures != _hasPictures) {
      setState(() => _hasPictures = hasPictures);
      if (hasPictures) _askForModels();
    }
  }

  /// The list of models says whether the one of this chat sees pictures. Without
  /// a connection nobody is told anything.
  void _askForModels() => _acts.machine.models
      .refresh(agentId: _acts.handle.details.value.agent.id)
      .ignore();

  @override
  void dispose() {
    composer.removeListener(_onDraft);
    super.dispose();
  }

  List<Ask> _asksHere(List<Ask> all) {
    final chatId = _acts.handle.details.value.ref?.chatId;
    return [
      for (final ask in all)
        if (ask.chat.chatId == chatId) ask,
    ];
  }

  // Sending.

  void _send(FcDraft draft, FcSendMode mode) {
    final desk = _acts.desk;
    // What the line above the field says when it is sent.
    final message = desk
        .messageOf(draft)
        .sharedAs(isShared: _acts.handle.details.value.isShared);
    if (desk.editing.value case final earlier?) {
      unawaited(_change(earlier, message));
    } else if (message.files.isEmpty &&
        message.text.startsWith('/') &&
        _acts.can(Ability.commands)) {
      unawaited(_runOrSend(message, mode));
    } else {
      _answerOrSend(message, mode);
    }
  }

  Future<void> _change(UserMessage earlier, ChatMessage message) async {
    final desk = _acts.desk
      ..endEditing()
      ..onSending();
    final isDone = await attempt(
      context,
      () => _acts.handle.edit(earlier.id, message),
    );
    if (!mounted) {
      if (!isDone) _acts.giveBack(message);
      return;
    }
    desk.onSent();
    if (isDone) return _acts.scroll.toEnd();
    desk
      ..beginEditing(earlier)
      ..controller.draft = FcDraft(
        text: message.text,
        attachments: [for (final file in message.files) desk.keep(file)],
      );
  }

  Future<void> _runOrSend(ChatMessage message, FcSendMode mode) async {
    final line = message.text.trim();
    final command = await _commands.commandOf(line);
    if (!mounted) {
      // What a command does would surprise somebody who has gone elsewhere.
      return command == null ? _acts.send(message) : _acts.giveBack(message);
    }
    if (command == null) return _answerOrSend(message, mode);
    if (command.name.replaceFirst('/', '') == 'model' &&
        !line.contains(' ') &&
        _acts.can(Ability.chooseModel)) {
      return _acts.chooseModel();
    }
    await _acts.run(line);
  }

  void _answerOrSend(ChatMessage message, FcSendMode mode) {
    final question = Pending.of(
      _acts.handle.timeline.value,
      _asksHere(_acts.machine.asks.value),
    ).question;
    if (question != null && message.files.isEmpty) {
      unawaited(_answer(question, message));
    } else {
      _acts.send(
        message,
        mode: mode == FcSendMode.queue && _acts.can(Ability.queue)
            ? SendMode.afterThis
            : SendMode.now,
      );
    }
  }

  Future<void> _answer(QuestionAsk ask, ChatMessage message) async {
    AskOutcome? outcome;
    final isDone = await attempt(context, () async {
      outcome = await _acts.handle.answer(ask, {
        ask.questions.single.id: [message.text.trim()],
      });
    });
    if (!isDone) return _acts.giveBack(message);
    // The agent does not wait for it any more, but should hear it all the same.
    if (outcome == AskOutcome.tooLate) _acts.send(message);
  }

  // Files.

  Future<void> _pick(Future<List<ChatFile>> Function() pick) async {
    // The chat can go while its menu is open.
    if (!mounted) return;
    await attempt(context, () async {
      final files = await pick();
      if (!mounted || files.isEmpty) return;
      _acts.desk
        ..addFiles(files)
        ..controller.focus();
    });
  }

  List<FcAction> _addMenu(MachineInfo info) {
    final words = context.words;
    final outside = ref.read(outsideProvider);
    return [
      if (info.can(Ability.attachments)) ...[
        FcAction(
          label: words.chatPhotos,
          icon: FcIcon.photos,
          onSelected: () => _pick(() => outside.pickPhotos(chat: _acts.chat)),
        ),
        FcAction(
          label: words.chatCamera,
          icon: FcIcon.camera,
          onSelected: () =>
              _pick(() async => [?await outside.takePicture(chat: _acts.chat)]),
        ),
        FcAction(
          label: words.chatFiles,
          icon: FcIcon.files,
          onSelected: () => _pick(outside.pickFiles),
        ),
      ],
      if (info.can(Ability.commands))
        FcAction(
          label: words.chatCommands,
          icon: FcIcon.command,
          section: 1,
          onSelected: () => composer
            ..draft = FcDraft(text: '/', attachments: composer.attachments)
            ..focus(),
        ),
    ];
  }

  /// False when a text was copied.
  Future<bool> _pasteFiles() async {
    final outside = ref.read(outsideProvider);
    try {
      final files = await outside.pasteFiles();
      if (files.isEmpty || !mounted) return false;
      _acts.desk.addFiles(files);
    } on Trouble catch (trouble) {
      final isGone = trouble.kind == TroubleKind.notFound;
      final isFile = isGone || trouble.kind == TroubleKind.tooLarge;
      // Whatever went wrong, a text can still be pasted.
      if (!isFile && !await outside.canPasteFiles()) return false;
      if (!mounted) return false;
      final words = context.words;
      FcHaptics.failed();
      showFcNotice(
        context,
        isGone ? words.chatPasteFailed : words.trouble(trouble),
      );
    }
    return true;
  }

  void _insert(KeyboardInsertedContent content) {
    final bytes = content.data;
    if (bytes == null || bytes.isEmpty) return;
    _acts.desk.addFiles([
      GivenFile(
        id: content.uri,
        name: context.words.chatImage,
        mimeType: content.mimeType,
        bytes: bytes,
      ),
    ]);
  }

  FcAttachment _keepPasted(String text) => _acts.desk.keep(
    PastedText(
      id: 'pasted ${DateTime.now().microsecondsSinceEpoch}',
      name: context.words.chatPastedText,
      text: text,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final ChatActs(:machine, :handle, :desk) = _acts;
    final details = handle.details.watch(context);
    final asks = _asksHere(machine.asks.watch(context));
    final info = machine.info.watch(context);
    final mood = ref.watch(linkMoodProvider(machine.id)).watch(context);
    final model = modelOf(machine.models.menu.watch(context), details);
    final pill = _pill(details, info);
    final canAttach = info.can(Ability.attachments);
    onWorking(isWorking: details.isRunning);
    followOwnCommands();
    final isTalking = ref.watch(talkDeskProvider).now.watch(context) != null;
    // A step of the agent changes the conversation and nothing here.
    return LiveBuilder(
      live: handle.timeline,
      select: (timeline) => Pending.of(timeline, asks),
      builder: (context, pending) => ValueListenableBuilder(
        valueListenable: desk.editing,
        builder: (context, editing, _) => FcComposer(
          controller: composer,
          hint: pending.question != null
              ? words.chatHintAnswer(details.agent.name)
              : words.chatHint(details.agent.name),
          onSend: _send,
          working: details.isRunning && editing == null,
          // Who gets the answer is chosen for each message.
          canSteer: info.can(Ability.steer) && details.messenger == null,
          canQueue: info.can(Ability.queue),
          onStop: _acts.stop,
          onTalk: () => context.cover(TalkCover(details.ref ?? widget.chat)),
          // The microphone belongs to the talk.
          onDictate: isTalking ? null : startDictating,
          dictation: dictation,
          add: _addMenu(info),
          pill: pill,
          gauge: fullnessOf(context, _acts, details),
          complete: info.can(Ability.commands)
              ? (query) => query.kind == FcCompletionKind.command
                    ? _commands.find(query.text, words)
                    : const []
              : null,
          onLongPaste: canAttach ? _keepPasted : null,
          onPaste: canAttach ? _pasteFiles : null,
          canPaste: canAttach ? ref.read(outsideProvider).canPasteFiles : null,
          onInsertContent: canAttach ? _insert : null,
          onOpenAttachment: (attachment) {
            if (desk.fileOf(attachment.id) case final file?) {
              _acts.open(file, among: desk.files);
            }
          },
          autofocus: widget.isToWrite,
          enterSends: ref.watch(preferencesProvider).returnSends.watch(context),
          audience: audienceOf(context, _acts.handle, details),
          above: _above(
            details,
            pending,
            mood: mood,
            model: model,
            isEditing: editing != null,
          ),
        ),
      ),
    );
  }

  /// From the top, what matters least first.
  List<Widget> _above(
    ChatDetails details,
    Pending pending, {
    required LinkMood mood,
    required ModelOption? model,
    required bool isEditing,
  }) {
    final words = context.words;
    final machine = _acts.machine;
    final isForRoutine = isNoticeDueFor(
      context,
      routine: pending.madeRoutine && machine.kind == MachineKind.phone,
    );
    return [
      if (pending.helpers.isNotEmpty)
        HelpersStrip(pending.helpers, acts: _acts),
      if (isNoticeDue || isForRoutine)
        FcConnectionStrip(
          icon: FcIcon.notifications,
          text: isForRoutine
              ? words.chatNotifyRoutine
              : words.chatNotifyOffer(details.agent.name),
          action: words.chatNotify,
          onAction: askForNotices,
        ),
      if (mood != LinkMood.fine && mood != LinkMood.brief) LinkStrip(machine),
      if (pending.queued.isNotEmpty)
        QueuedStrip(pending.queued, isHeld: pending.isHeld, acts: _acts),
      if (_hasPictures && model?.seesImages == false)
        FcConnectionStrip(
          icon: FcIcon.hide,
          text: words.chatNoImages(model!.name),
          action: words.chatChooseModel,
          onAction: _acts.chooseModel,
        ),
      for (final command in ownCommands)
        OwnCommandStrip(
          command,
          onStop: () => stopOwnCommand(command.id),
          key: ValueKey(command.id),
        ),
      if (isEditing)
        FcConnectionStrip(
          icon: FcIcon.edit,
          text: words.chatEditing,
          action: words.appCancel,
          onAction: _acts.desk.endEditing,
        ),
    ];
  }

  FcComposerPill? _pill(ChatDetails details, MachineInfo info) {
    if (!info.can(Ability.chooseModel)) return null;
    final words = context.words;
    final model =
        modelNameOf(_acts.machine.models.menu.watch(context), details) ??
        words.chatModelUsual;
    return FcComposerPill(
      label: model,
      detail: switch (details.effort) {
        final effort? when effort.isNotEmpty => words.effort(effort),
        _ => null,
      },
      hint: words.chatModelHint,
      onTap: _acts.chooseModel,
    );
  }
}
