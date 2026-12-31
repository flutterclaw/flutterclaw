import 'package:fc_client/fc_client.dart' show Ask, ChatRef, QuestionAsk;
import 'package:fc_native/fc_native.dart'
    show NoticeAgent, NoticeButton, NoticeSpec, NoticeTopic;
import 'package:fc_runtime/fc_runtime.dart' show HostNotice, NoticeKind;

import '../../app/look/abilities.dart';
import '../../app/navigation/place.dart';
import '../../app/needs_you.dart';
import '../../words/words.dart';
import 'agent_faces.dart';
import 'ask_texts.dart';
import 'notice_load.dart';

/// Writes notifications: what they say, what a locked phone hides, and what can
/// be answered without opening the app.
final class NoticeMaker {
  NoticeMaker({
    required this.faces,
    required this._words,
    required this._showsContent,
    required this._isLocked,
    required this._now,
    required this._phoneId,
    required this._run,
  });

  final AgentFaces faces;
  final Words Function() _words;

  /// The setting "Show what agents say".
  final bool Function() _showsContent;

  /// Whether the app asks who holds the phone before it opens.
  final bool Function() _isLocked;
  final DateTime Function() _now;
  final String _phoneId;
  final String _run;

  Words get words => _words();
  AskTexts get asks => AskTexts(words);

  static String idOfAsk(String machineId, String askId) =>
      'ask:$machineId:$askId';
  String idOfAskHere(String askId) => idOfAsk(_phoneId, askId);
  static String idOfReply(ChatRef chat) =>
      'reply:${chat.machineId}:${chat.agentId}:${chat.chatId}';

  String idOf(Need need) => switch (need) {
    AskNeed(:final ask) => idOfAsk(ask.chat.machineId, ask.id),
    _ => 'need:$_run:${need.id}',
  };

  /// Null for a request that has run out.
  NoticeSpec? ofNeed(Need need, {bool isSilent = false}) => switch (need) {
    AskNeed(:final ask) => _ofAsk(ask, isSilent: isSilent),
    LendingNeed(:final lending) => () {
      final request = lending.request;
      final machineId = request.borrower.machineId;
      final agentId = request.borrower.agentId;
      final machine = faces.machineName(machineId, words) ?? machineId;
      final title = agentId == null
          ? words.lendSomebodyOn(machine)
          : words.lendAgentOn(faces.of(machineId, agentId).name, machine);
      return _ofOther(
        need,
        title: title,
        body: switch (request.detail) {
          null || '' => words.lent(request.action),
          final detail => words.lendWhat(
            words.lent(request.action),
            shortened(words.revealed(detail)),
          ),
        },
        // It cannot be allowed here: the phone may have to ask the user for a
        // permission of its own, which only works in the app.
        canRefuse: true,
        lendingId: lending.id,
        isSilent: isSilent,
      );
    }(),
    SignInNeed(:final request) => _ofOther(
      need,
      title: switch (request.browser) {
        '' => words.inboxSignInUnknown,
        final browser => words.inboxSignIn(shortened(words.revealed(browser))),
      },
      body: words.inboxSignInWho,
      isSilent: isSilent,
    ),
    PairingNeed(:final request) => _ofOther(
      need,
      title: request.role == 'node'
          ? words.inboxPairingNode(shortened(words.revealed(request.label)))
          : words.inboxPairing(shortened(words.revealed(request.label))),
      body: words.inboxPairingWho,
      isSilent: isSilent,
    ),
    HelperNeed(:final helper) => _ofOther(
      need,
      title: words.inboxHelperAsks(shortened(words.revealed(helper.name))),
      body: words.inboxHelperWho,
      isSilent: isSilent,
    ),
    SenderNeed(:final request) => _ofOther(
      need,
      title: switch (request.senderName) {
        final name? when request.isGroup => words.inboxGroup(
          words.revealed(name),
        ),
        null when request.isGroup => words.inboxGroupUnnamed,
        _ when request.mayBeOwner => words.channelsMeTitle,
        final name => words.inboxSender(
          words.revealed(name ?? request.senderId),
        ),
      },
      body: request.mayBeOwner
          ? words.inboxSenderMeWho
          : request.isGroup
          ? words.inboxGroupWho
          : words.inboxSenderWho,
      isSilent: isSilent,
    ),
  };

  NoticeSpec? _ofAsk(Ask ask, {required bool isSilent}) {
    final left = ask.expiresAt?.difference(_now()).inSeconds;
    if (left != null && left <= 0) return null;
    final chat = ask.chat;
    final face = faces.of(chat.machineId, chat.agentId);
    final text = asks.textOf(ask, face.name);
    return _spec(
      id: idOfAsk(chat.machineId, ask.id),
      topic: ask is QuestionAsk ? NoticeTopic.questions : NoticeTopic.approvals,
      threadId: '$chat',
      agent: face.agent,
      title: text.title,
      body: [
        ?switch (faces.machineName(chat.machineId, words)) {
          final machine? => words.askOn(machine),
          null => null,
        },
        text.body,
      ].where((line) => line.isNotEmpty).join('\n'),
      hidden: words.noticeWaits(face.name),
      buttons: asks.buttonsOf(
        ask,
        showsContent: _showsContent(),
        isLocked: _isLocked(),
      ),
      load: loadOfAsk(ask),
      isSilent: isSilent,
      expiresIn: left,
    );
  }

  NoticeLoad loadOfAsk(Ask ask) => NoticeLoad(
    place: NoticeLoad.placeOfChat(ask.chat),
    chat: ask.chat,
    machineId: ask.chat.machineId,
    askId: ask.id,
  );

  NoticeSpec _ofOther(
    Need need, {
    required String title,
    required String body,
    required bool isSilent,
    bool canRefuse = false,
    String? lendingId,
  }) => _spec(
    id: idOf(need),
    topic: NoticeTopic.approvals,
    title: title,
    body: body,
    hidden: words.noticeSomebodyWaits,
    buttons: [
      if (canRefuse) noticeButton(NoticeButtons.deny, words.chatDontAllow),
    ],
    load: NoticeLoad(place: NoticeLoad.inbox, lendingId: lendingId, run: _run),
    isSilent: isSilent,
  );

  /// Of the agents of this phone.
  NoticeSpec ofHost(HostNotice notice, {bool isSilent = false}) {
    final agentId = notice.agentId;
    final chat = switch (notice.sessionId) {
      null => null,
      final session => ChatRef(
        machineId: _phoneId,
        agentId: agentId,
        chatId: session,
      ),
    };
    final face = faces.of(_phoneId, agentId, name: notice.title);
    final isReply = notice.kind == NoticeKind.reply;
    final prompt = notice.promptId;
    return _spec(
      id: idOfHost(notice),
      topic: switch (notice.kind) {
        NoticeKind.approval ||
        NoticeKind.signIn ||
        NoticeKind.sender => NoticeTopic.approvals,
        NoticeKind.question => NoticeTopic.questions,
        NoticeKind.reply => NoticeTopic.replies,
        NoticeKind.routine => NoticeTopic.routines,
        NoticeKind.failure => NoticeTopic.problems,
      },
      threadId: chat?.toString(),
      agent: agentId.isEmpty ? null : face.agent,
      title: notice.title,
      body: shortened(notice.body),
      hidden: switch (notice.kind) {
        NoticeKind.approval ||
        NoticeKind.question => words.noticeWaits(face.name),
        NoticeKind.signIn || NoticeKind.sender => words.noticeSomebodyWaits,
        // Names a messenger and nobody.
        _ when notice.id.startsWith(channelNotice) => notice.title,
        _ => words.noticeNews(face.name),
      },
      buttons: [if (isReply && chat != null) replyButton],
      load: NoticeLoad(
        place: _placeOf(notice, chat),
        chat: chat,
        machineId: prompt == null ? null : _phoneId,
        askId: prompt,
      ),
      isSilent: isSilent,
    );
  }

  /// The same as [idOf] for what the inbox shows as well.
  String idOfHost(HostNotice notice) => switch (notice) {
    HostNotice(promptId: final prompt?) => idOfAskHere(prompt),
    HostNotice(kind: NoticeKind.sender, :final id) =>
      'need:$_run:sender ${id.substring(senderNotice.length)}',
    _ => notice.id,
  };

  /// How the agents of this phone call a notice about somebody who wrote to
  /// them for the first time, followed by the id of the request.
  static const String senderNotice = 'sender:';

  /// The same for a messenger that has stopped, followed by its id.
  static const String channelNotice = 'channel-';

  /// Those of routines, as the runtime names them.
  static const String routineNotice = 'cron-';

  /// The page of a messenger, where it can be repaired.
  static Place placeOfChannel(String id) => Place(
    covers: [
      SettingsCover([const ChannelsSpot(), ChannelSpot(id)]),
    ],
  );

  Place _placeOf(HostNotice notice, ChatRef? chat) => switch (notice.kind) {
    // The result of a routine is in its chat, and why it has failed is where it
    // is set up.
    _ when chat != null && notice.kind != NoticeKind.failure =>
      NoticeLoad.placeOfChat(chat),
    _ when notice.id.startsWith(routineNotice) => Place(
      destination: Destination.routines,
      trails: {
        Destination.routines: [
          // Behind the sign stands which of its notices it is.
          RoutineSpot(
            _phoneId,
            notice.id.substring(routineNotice.length).split('#').first,
          ),
        ],
      },
    ),
    _ when notice.id.startsWith(channelNotice) => placeOfChannel(
      notice.id.substring(channelNotice.length),
    ),
    _ when chat != null => NoticeLoad.placeOfChat(chat),
    _ => NoticeLoad.inbox,
  };

  /// An agent on another machine is done.
  NoticeSpec ofReply(ChatRef chat, String text, {String? title}) {
    final face = faces.of(chat.machineId, chat.agentId);
    return _spec(
      id: idOfReply(chat),
      topic: NoticeTopic.replies,
      threadId: '$chat',
      agent: face.agent,
      title: face.name,
      body: shortened(text.isEmpty ? title ?? words.noticeRunDone : text),
      hidden: words.noticeNews(face.name),
      buttons: [replyButton],
      load: NoticeLoad(place: NoticeLoad.placeOfChat(chat), chat: chat),
    );
  }

  /// Something the user did in the notification [about] came to nothing.
  NoticeSpec ofTrouble(
    String about,
    NoticeLoad load,
    String title,
    String text, {
    bool isSilent = false,
  }) => _spec(
    id: 'trouble:$about',
    topic: NoticeTopic.problems,
    title: title,
    body: text,
    hidden: text,
    buttons: const [],
    load: NoticeLoad(place: load.place),
    isSilent: isSilent,
  );

  static String idOfApp(String id) => 'app:$id';

  /// The app speaks for itself. A tap leads to [place], or only opens the app.
  NoticeSpec ofApp(
    String id,
    String title,
    String text, {
    Place place = const Place(),
  }) => _spec(
    id: idOfApp(id),
    topic: NoticeTopic.problems,
    title: title,
    body: text,
    hidden: text,
    buttons: const [],
    load: NoticeLoad(place: place),
  );

  NoticeButton get replyButton {
    final isLocked = _isLocked();
    return noticeButton(
      NoticeButtons.reply,
      words.noticeReply,
      // Messages of the user make agents do things.
      needsUnlock: true,
      opensApp: isLocked,
      // Nobody should type what cannot be sent from here.
      hint: isLocked ? null : words.noticeReplyHint,
    );
  }

  /// [notice] with the buttons it would have now, if it is about a message. What
  /// else can be answered is made anew from what waits.
  NoticeSpec renewed(NoticeSpec notice) {
    if (notice.topic != NoticeTopic.replies || notice.buttons.isEmpty) {
      return notice;
    }
    return NoticeSpec(
      id: notice.id,
      topic: notice.topic,
      threadId: notice.threadId,
      agent: notice.agent,
      title: notice.title,
      body: notice.body,
      hiddenText: notice.hiddenText,
      buttons: [replyButton],
      payload: notice.payload,
      isSilent: true,
      atMillis: notice.atMillis,
      expiresInSeconds: notice.expiresInSeconds,
    );
  }

  NoticeButton get stopButton =>
      noticeButton(NoticeButtons.stop, words.chatStop);

  NoticeSpec _spec({
    required String id,
    required NoticeTopic topic,
    required String title,
    required String body,
    required String hidden,
    required List<NoticeButton> buttons,
    required NoticeLoad load,
    String? threadId,
    NoticeAgent? agent,
    bool isSilent = false,
    int? expiresIn,
  }) {
    final showsContent = _showsContent();
    return NoticeSpec(
      id: id,
      topic: topic,
      threadId: threadId,
      agent: agent,
      title: showsContent ? title : agent?.name ?? 'FlutterClaw',
      body: showsContent ? body : hidden,
      hiddenText: hidden,
      buttons: buttons,
      payload: load.encode(),
      isSilent: isSilent,
      atMillis: _now().millisecondsSinceEpoch,
      expiresInSeconds: expiresIn,
    );
  }
}
