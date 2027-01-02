import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/model_sheet.dart';
import '../../app/services/app_services.dart';
import '../../app/services/speech.dart';
import '../../app/state/joined_drafts.dart';
import '../../words/words.dart';
import '../chats/chat_deeds.dart' show ExportedChat;
import '../settings/links.dart' show Links;
import '../talk/talk_desk.dart';
import 'change_model.dart';
import 'chat_sounds.dart';
import 'composer/draft_desk.dart';
import 'composer/linux_offer.dart';
import 'following.dart';
import 'lines/stop_place.dart';
import 'repairs.dart';
import 'views/file_viewer.dart';
import 'views/links.dart';

/// What the user can do in one open chat. The same object for as long as the chat
/// is open, so that a message is not built again because of its buttons.
final class ChatActs {
  ChatActs({
    required this.machine,
    required this.handle,
    required this.desk,
    required this.scroll,
    required this.sounds,
    required this._chat,
    required this._page,
    required this._ref,
  }) : stopsBelow = StopPlace(handle, desk) {
    desk.controller.addListener(_onFiles);
    _items = handle.timeline.changes.listen((_) => _onFiles());
    _following = Following(this);
  }

  final Machine machine;
  final ChatHandle handle;
  final DraftDesk desk;
  final FcTranscriptController scroll;

  final ChatRef _chat;

  /// Of the page. What is said about a message has to outlive the message.
  final BuildContext _page;
  final WidgetRef _ref;

  /// The item that is being read aloud.
  final ValueNotifier<String?> reading = ValueNotifier(null);

  /// Whether the user has the chat before their eyes.
  final ValueNotifier<bool> isLookedAt = ValueNotifier(false);

  /// Things that take a moment, by what they are about. A second tap does nothing.
  final ValueNotifier<Set<Object>> busy = ValueNotifier(const {});

  /// Whether the composer has the button that stops the agent.
  final StopPlace stopsBelow;

  late final Repairs repairs = Repairs(this, _page, _ref);
  late final Following _following;

  /// Plays voice messages where they are.
  final ChatSounds sounds;
  late final StreamSubscription<Timeline> _items;

  /// A recording that was sent, removed or thrown away has no button any more that
  /// would stop it.
  void _onFiles() {
    if (sounds.playing case final id? when !_hasFile(id)) sounds.leave();
  }

  bool _hasFile(String id) {
    bool isIn(List<ChatFile> files) => files.any((file) => file.id == id);
    return isIn(desk.files) ||
        handle.timeline.value.items.any(
          (item) => switch (item) {
            UserMessage(:final files) ||
            AgentReply(:final files) => isIn(files),
            Work(:final entries) => entries.any(
              (entry) => entry is ToolStep && isIn(entry.files),
            ),
            _ => false,
          },
        );
  }

  /// The present name of the chat.
  ChatRef get chat => handle.details.value.ref ?? _chat;

  Words get _words => _page.words;
  AgentSummary get _agent => handle.details.value.agent;
  bool can(Ability ability) => machine.info.value.can(ability);

  /// Does [action], and says so when it fails. Nothing with the same [key] begins
  /// before it is done. False if it did not work.
  Future<bool> perform(
    Future<void> Function() action, {
    Object? key,
    String? done,
  }) async {
    if (key != null) {
      if (busy.value.contains(key)) return false;
      busy.value = {...busy.value, key};
    }
    final isDone = _page.mounted && await attempt(_page, action, done: done);
    if (key != null && !_isClosed) {
      busy.value = {...busy.value}..remove(key);
    }
    return isDone;
  }

  /// The user has left the chat. What was on its way then still arrives.
  bool _isClosed = false;

  /// What reads aloud here. Nothing can be looked up while the page goes away.
  Speech? _speech;

  void close() {
    _isClosed = true;
    repairs.close();
    _following.close();
    unawaited(_items.cancel());
    desk.controller.removeListener(_onFiles);
    stopsBelow.dispose();
    sounds.dispose();
    if (_speech case final speech? when reading.value != null) {
      unawaited(speech.hush());
    }
    isLookedAt.dispose();
    reading.dispose();
    busy.dispose();
  }

  // Messages.

  void send(ChatMessage message, {SendMode mode = SendMode.now}) {
    _sendAll([message], mode);
    if (!_isClosed) scroll.toEnd();
  }

  void _sendAll(List<ChatMessage> messages, SendMode mode) {
    if (_isClosed) return _comeBack((chat) => _sendIn(chat, messages, mode));
    desk.onSending();
    final talk = _ref.read(talkDeskProvider);
    for (final message in messages) {
      final id = handle.send(message, mode: mode);
      talk.wrote(chat, id, message.text);
    }
    desk.onSent();
  }

  static void _sendIn(
    ChatHandle chat,
    List<ChatMessage> messages,
    SendMode mode,
  ) {
    // The chat forgets it with the first message.
    final draft = chat.draft.value;
    for (final message in messages) {
      chat.send(message, mode: mode);
    }
    chat.saveDraft(draft);
  }

  /// Gives the user back what could not be sent: into the composer, or into the
  /// draft for when they come back.
  void giveBack(ChatMessage message) {
    if (!_isClosed) return desk.giveBack(message);
    _comeBack((chat) => chat.saveDraft(message.followedBy(chat.draft.value)));
  }

  /// Does something in the chat after the user has left it.
  void _comeBack(void Function(ChatHandle chat) action) {
    final chat = machine.openChat(_chat.agentId, _chat.chatId);
    action(chat);
    chat.close();
  }

  void resend(String itemId) => handle.resend(itemId);

  /// Takes a message that waits back into the composer.
  Future<void> takeBack(String itemId) async {
    final message = await _take(itemId);
    if (message == null) return;
    giveBack(message);
    if (!_isClosed) desk.controller.focus();
  }

  Future<void> discard(String itemId) async {
    final message = await _take(itemId);
    if (message == null || !_page.mounted) return;
    showFcNotice(
      _page,
      _words.chatDiscarded,
      icon: FcIcon.delete,
      action: _words.appUndo,
      onAction: () => _sendAll([message], SendMode.afterThis),
    );
  }

  /// Throws all of [messages] away.
  Future<void> discardAll(List<UserMessage> messages) async {
    final taken = <ChatMessage>[];
    for (final message in messages) {
      if (await _take(message.id) case final one?) taken.add(one);
    }
    if (taken.isEmpty || !_page.mounted) return;
    showFcNotice(
      _page,
      _words.chatDiscarded,
      icon: FcIcon.delete,
      action: _words.appUndo,
      onAction: () => _sendAll(taken, SendMode.afterThis),
    );
  }

  Future<ChatMessage?> _take(String itemId) async {
    ChatMessage? message;
    final isDone = await perform(
      () async => message = await handle.takeBack(itemId),
      key: itemId,
    );
    if (isDone && message == null && _page.mounted) {
      showFcNotice(_page, _words.chatTooLate);
    }
    return message;
  }

  void sendNow(String itemId) =>
      unawaited(perform(() => handle.sendNow(itemId), key: itemId));

  void beginEditing(UserMessage message) => desk.beginEditing(message);

  void branch(String itemId) => unawaited(
    perform(() async {
      final chat = await handle.branch(itemId);
      if (_page.mounted) _page.open(ChatSpot(chat));
    }, key: 'branch'),
  );

  // The agent.

  void stop() => unawaited(perform(handle.stop, key: 'stop'));
  void goOn() => unawaited(perform(handle.goOn, key: 'on'));
  void regenerate() => unawaited(perform(sayAgain, key: 'again'));

  /// Until the machine has the last message again, it is kept as the draft. That
  /// is not for the composer.
  Future<void> sayAgain() async {
    desk.onSending();
    await handle.regenerate();
    if (!_isClosed) desk.onSent();
  }

  /// Says it as the user would, because an answer that ran out of room is over
  /// for the machine.
  void askToContinue() => send(ChatMessage(text: _words.chatContinueSaid));

  /// Is [busy] while the older messages are summarized.
  static const String compacting = 'compact';

  /// Completes with whether it worked.
  Future<bool> compact() =>
      perform(handle.compact, key: compacting, done: _words.chatSummarized);

  /// [onChosen] runs when the chat has another model.
  void chooseModel({VoidCallback? onChosen}) {
    final details = handle.details.value;
    unawaited(
      showModelSheet(
        _page,
        machine: machine,
        agentId: details.agent.id,
        modelId: details.modelId,
        provider: details.modelProvider,
        effort: details.effort,
        // After a failure, which may be about the lists themselves.
        asksAgain: onChosen != null,
        machineAsks: asksFirst(machine),
        onModel: (model) => _setModel(model, onChosen),
        onEffort: can(Ability.chooseEffort)
            ? (effort) => perform(() => handle.setEffort(effort))
            : null,
      ),
    );
  }

  Future<void> _setModel(ModelOption model, VoidCallback? onChosen) =>
      perform(() async {
        if (await changeModel(_page, handle, model)) onChosen?.call();
      });

  // What is in a message.

  /// Reads [text] aloud, or stops it.
  Future<void> read(String itemId, String text) async {
    final speech = _ref.read(speechProvider);
    _speech = speech;
    final isReading = reading.value == itemId;
    if (_ref.read(talkDeskProvider).now.value != null) {
      return showFcNotice(_page, _words.chatSoundBusy);
    }
    if (reading.value != null) await speech.hush();
    if (_isClosed) return;
    reading.value = isReading ? null : itemId;
    if (isReading) return;
    await perform(() => speech.say(text));
    if (!_isClosed && reading.value == itemId) reading.value = null;
  }

  void openLink(Uri address) =>
      followLink(_page, _ref, address, machine: machine, agentId: _agent.id);

  void openHelper(String chatId) => _page.open(
    ChatSpot(
      ChatRef(machineId: machine.id, agentId: _agent.id, chatId: chatId),
    ),
  );

  void open(ChatFile file, {List<ChatFile> among = const []}) =>
      openFile(_page, _ref, file, among: among, onLink: openLink);

  List<FcAction> actionsOf(ChatFile file) => fileActions(_page, _ref, file);

  void shareText(String text) => unawaited(
    perform(() => _ref.read(outsideProvider).share(text: text, from: _page)),
  );

  /// About an answer that nobody should get. Google Play asks for a way to say so.
  void report(String text, {String? model}) =>
      openLink(Links.answerReport(text, model: model));

  // The chat.

  void openDetails() {
    final show = _ref.read(preferencesProvider).showDetails;
    final chat = handle.details.value.ref;
    if (FcPanes.showsInspector(_page)) {
      show.value = !show.value;
    } else if (chat != null) {
      _page.open(ChatDetailsSpot(chat));
    }
  }

  Future<void> share() async {
    final chat = handle.details.value.ref;
    if (chat == null) return;
    final outside = _ref.read(outsideProvider);
    final page = _page;
    await perform(() async {
      final export = await machine.export(chat);
      if (!page.mounted) return;
      await outside.share(files: [ExportedChat(chat, export)], from: page);
    }, key: 'share');
  }

  /// Follows what a command wants of the app.
  Future<void> run(String line) async {
    if (await offersLinux(_page, _ref, machine, line)) {
      return giveBack(ChatMessage(text: line));
    }
    CommandReply? reply;
    // Some machines take a command as a message.
    desk.onSending();
    final isDone = await perform(() async => reply = await handle.run(line));
    if (!_isClosed) desk.onSent();
    if (!isDone) return giveBack(ChatMessage(text: line));
    if (_isClosed || !_page.mounted) return;
    switch (reply) {
      case CommandDone() || null:
        scroll.toEnd();
      case CommandOpensChat(:final chat):
        AppNavigator.of(_page).go(Destination.chats, [ChatSpot(chat)]);
      case CommandFillsComposer(:final text):
        giveBack(ChatMessage(text: text));
        desk.controller.focus();
    }
  }

  String get machineName => machine.nameFor(_words);
}
