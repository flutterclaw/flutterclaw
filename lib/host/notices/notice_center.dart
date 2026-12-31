import 'dart:async';

import 'package:fc_client/fc_client.dart' show ChatRef, Fleet, Live, Trouble;
import 'package:fc_native/fc_native.dart'
    show
        NativeException,
        NativeNotices,
        NativePill,
        NativeScreen,
        NativeSettingsPage,
        NoticeEvent;
import 'package:fc_runtime/fc_runtime.dart'
    show HostNotice, HostNotifier, WorkLease;
import 'package:logging/logging.dart';

import '../../app/navigation/place.dart';
import '../../app/needs_you.dart';
import '../../app/services/lending_desk.dart';
import '../../app/state/preferences.dart';
import '../../features/machines/notify.dart' as machines;
import '../../local/this_phone.dart' show AgentProfile;
import '../../words/words.dart';
import 'agent_faces.dart';
import 'answer_desk.dart';
import 'bar_questions.dart';
import 'need_notices.dart';
import 'notice_board.dart';
import 'notice_maker.dart';
import 'phone_notices.dart';
import 'reply_watch.dart';
import 'run_display.dart';
import 'run_step.dart';
import 'work_pill.dart';

final Logger _log = Logger('host.notices');

/// What the app itself has to say.
enum AppNews {
  /// The agents of this phone wait for the user, because the app has ended right
  /// after its start several times.
  paused,

  /// They do not work any more, or could not start.
  stopped,

  /// An agent needs a permission that only the app on the screen can ask for.
  permission,

  /// Android does not let them be reached now.
  unreachable,

  /// They work again after they could not be reached for a while.
  outage,

  /// A messenger cannot go on without the user.
  messenger,

  /// The company of an account turns the agents down.
  account;

  /// It is so until the user does something about it, and looking at the app is
  /// not enough.
  bool get stays => this == messenger || this == account;
}

/// Every notification of the app comes from here: those of the agents of this
/// phone, those about other machines, and those that show work in progress.
///
/// While the app is on the screen, only the end of a routine appears: it comes
/// by itself, on no page the user looks at. Everything else they should know
/// then is on the screen too, and nothing may cover what they are doing.
final class NoticeCenter implements HostNotifier {
  NoticeCenter(
    NativeNotices native, {
    required bool isAndroid,
    required Preferences preferences,
    required Words Function() words,
    required DateTime Function() now,
    required String phoneId,
    required String run,
    required bool Function() isForeground,
    required Future<WorkLease> Function(Duration atMost) hold,
    required Future<void> Function(NativeSettingsPage page) openSettings,
    required void Function(RunStep step) onStep,
    NativeScreen? screen,
    NativePill? pill,
  }) : _isForeground = isForeground,
       _native = native {
    bool notifiesAbout(String machineId) =>
        machines.notifiesAbout(preferences, machineId).value;
    final showsContent = preferences.flag(contentSetting, or: true);
    final isLocked = preferences.isLocked;
    _faces = AgentFaces(preferences);
    _maker = NoticeMaker(
      faces: _faces,
      words: words,
      showsContent: () => showsContent.value,
      isLocked: () => isLocked.value,
      now: now,
      phoneId: phoneId,
      run: run,
    );
    _board = NoticeBoard(native);
    _needs = NeedNotices(
      _board,
      _maker,
      isForeground: isForeground,
      memory: preferences.text('notices.shown'),
      notifiesAbout: notifiesAbout,
      now: now,
    );
    _replies = ReplyWatch(
      _board,
      _maker,
      isForeground: isForeground,
      notifiesAbout: notifiesAbout,
    );
    _runs = RunDisplay(
      native,
      _maker,
      isAndroid: isAndroid,
      isForeground: isForeground,
      showsContent: () => showsContent.value,
      onStep: onStep,
      now: now,
      pill: pill == null
          ? null
          : PillDisplay(
              pill,
              isWanted: preferences.flag(PillDisplay.setting, or: true),
              showsContent: () => showsContent.value,
              words: words,
            ),
    );
    _answers = AnswerDesk(
      board: _board,
      needs: _needs,
      maker: _maker,
      hold: hold,
      stop: _stop,
      onSent: _replies.expect,
      onRunHidden: _runs.hidden,
      confirm: _confirm,
      isLocked: () => isLocked.value,
      run: run,
    );
    if (screen != null) {
      _bar = BarQuestions(
        screen,
        _maker,
        phoneId: phoneId,
        isForeground: isForeground,
        showsContent: () => showsContent.value,
        isLocked: () => isLocked.value,
        lead: _answers.opened.add,
      );
    }
    permission = PhoneNotices(
      native,
      openSettings: openSettings,
      words: words,
      pill: pill,
    );
    _listening
      ..add(showsContent.changes.listen((_) => _needs.review()))
      ..add(isLocked.changes.listen((_) => _renewButtons()));
  }

  /// "Show what agents say", in the settings of the app.
  static const String contentSetting = 'settings.lockScreenContent';

  final NativeNotices _native;
  final bool Function() _isForeground;
  late final AgentFaces _faces;
  late final NoticeMaker _maker;
  late final NoticeBoard _board;
  late final NeedNotices _needs;
  late final ReplyWatch _replies;
  late final RunDisplay _runs;
  late final AnswerDesk _answers;

  /// Null where agents cannot operate other apps.
  BarQuestions? _bar;
  final List<StreamSubscription<Object?>> _listening = [];
  Fleet? _fleet;

  /// What the user has not seen in the app yet. An earlier process may have
  /// left any of them.
  final Set<String> _told = {
    for (final news in AppNews.values)
      if (!news.stays) news.name,
  };

  /// For the settings and the first start.
  late final PhoneNotices permission;

  /// Where the user wants to go, because they tapped a notification. The last
  /// one waits until somebody listens.
  Stream<Place> get opened => _answers.opened.stream;

  /// Call it once, before anything is shown. Does not wait for the phone.
  void start() {
    _runs.clear();
    unawaited(permission.nameTopics());
    unawaited(permission.refresh());
    // What was pressed while nobody ran comes first.
    _listening.add(
      _native.events.listen(
        _take,
        onError: (Object error) => _log.warning('No answers: $error'),
      ),
    );
  }

  void _take(NoticeEvent event) => _answers.take(event);

  /// Connects the notices with what the screens show. Until then, only the
  /// agents of this phone can say something, and answers wait.
  void attach({
    required Fleet fleet,
    required Live<List<AgentProfile>> phoneAgents,
    required Live<List<Need>> needs,
    required LendingDesk lending,
  }) {
    _fleet = fleet;
    _faces.attach(fleet, phoneAgents);
    _needs.take(needs.value);
    _listening
      ..add(needs.changes.listen(_needs.take))
      ..add(phoneAgents.changes.listen((_) => _needs.review()));
    _replies.attach(fleet);
    _runs.attach(fleet);
    _answers.attach(fleet, lending);
    _bar?.attach(fleet, needs);
  }

  @override
  void show(HostNotice notice) {
    if (notice.promptId != null || _isOfSender(notice.id)) {
      return _needs.show(notice);
    }
    if (!_isForeground() || _isUnseenRoutine(notice)) {
      _board.show(_maker.ofHost(notice));
    } else if (notice.id.startsWith(NoticeMaker.channelNotice)) {
      _later[notice.id] = notice;
    }
  }

  /// Messengers that ended while the app was on the screen, perhaps before
  /// nobody or on another page. It is said once, so not before the user leaves.
  final Map<String, HostNotice> _later = {};

  /// The user waits for an answer in [chat], and has no page of it open.
  void expectReply(ChatRef chat) => _replies.expect(chat);

  /// The chat on the screen, if there is one.
  ChatRef? _front;

  /// The user is reading [chat], so there is nothing to tell about it. Null
  /// when no chat is on the screen.
  void chatInFront(ChatRef? chat) {
    _front = chat;
    if (chat != null) _board.dismissThread('$chat');
  }

  bool _isUnseenRoutine(HostNotice notice) =>
      notice.id.startsWith(NoticeMaker.routineNotice) &&
      (notice.sessionId == null || notice.sessionId != _front?.chatId);

  /// Nothing the notifications tell about exists any more.
  void clear() => _board.clear();

  /// The app itself has something to say. Nothing appears while the user is
  /// looking at the app. News of the same kind replace each other, unless they
  /// are [about] different things. A tap leads to [place].
  void tell(
    AppNews news, {
    required String title,
    required String text,
    String? about,
    Place place = const Place(),
  }) {
    if (_isForeground()) return;
    final id = _nameOf(news, about);
    if (!news.stays) _told.add(id);
    _board.show(_maker.ofApp(id, title, text, place: place));
  }

  /// That is not so any more.
  void takeBack(AppNews news, {String? about}) {
    final id = _nameOf(news, about);
    _told.remove(id);
    _board.dismiss(NoticeMaker.idOfApp(id));
  }

  static String _nameOf(AppNews news, String? about) =>
      about == null ? news.name : '${news.name}:$about';

  @override
  void dismiss(String id) {
    if (id.startsWith('prompt:') || _isOfSender(id)) return _needs.dismiss(id);
    _later.remove(id);
    _board.dismiss(id);
  }

  static bool _isOfSender(String id) => id.startsWith(NoticeMaker.senderNotice);

  /// The user came or went.
  void foregroundChanged() {
    if (_isForeground()) {
      _answers.userCame();
      for (final id in _told) {
        _board.dismiss(NoticeMaker.idOfApp(id));
      }
      _told.clear();
      unawaited(permission.refresh());
    } else {
      _later
        ..forEach((_, notice) => _board.show(_maker.ofHost(notice)))
        ..clear();
    }
    _renewButtons();
    _bar?.review();
    _replies.foregroundChanged();
    _runs.review();
  }

  /// Gives what is visible the buttons it should have now. While the app is on
  /// the screen, that waits until the user has left it.
  void _renewButtons() {
    _needs.review();
    if (!_isForeground()) _board.renew(_maker.renewed);
  }

  /// An agent of this phone began to work, or none does any more.
  void busyChanged({required bool isBusy}) => _runs.isBusy = isBusy;

  /// The language has changed.
  void wordsChanged() {
    unawaited(permission.nameTopics());
    _needs.review();
  }

  Future<void> _confirm(String receipt) async {
    try {
      await _native.confirm(receipt);
    } on NativeException catch (error) {
      _log.warning('A pressed button will come again: ${error.code.name}');
    }
  }

  Future<void> _stop(ChatRef chat) async {
    final handle = _fleet
        ?.find(chat.machineId)
        ?.openChat(chat.agentId, chat.chatId);
    try {
      await handle?.stop();
    } on Trouble catch (trouble) {
      _log.warning('A run could not be stopped: ${trouble.kind.name}');
      rethrow;
    } finally {
      handle?.close();
    }
  }

  /// Leaves the notifications: they are still true.
  Future<void> close() async {
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _bar?.close();
    _answers.close();
    _replies.close();
    permission.close();
    await _runs.close();
    await _board.settled;
  }
}
