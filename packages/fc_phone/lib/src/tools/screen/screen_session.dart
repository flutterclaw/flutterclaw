import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../../phone/phone_error.dart';
import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import 'agent_chats.dart';
import 'screen_deal.dart';
import 'screen_picture.dart';

/// The screen in the hands of one turn, from the first app the user allowed
/// until the turn ends or the user stops it.
final class ScreenSession {
  ScreenSession(
    this.screen, {
    required this.turn,
    required this.turnId,
    required this.agentId,
    required this.sessionId,
    required this._patience,
    required this._clock,
    required this.agentChats,
  });

  /// What an agent hears that goes on in a turn whose control has ended.
  static String wordsFor(ScreenStop why) => switch (why) {
    ScreenStop.user =>
      'The user stopped it. Do not go on with the screen in this turn. Tell '
          'them what is done and what is not.',
    ScreenStop.lock =>
      'The screen of the phone was switched off, which ends it. Do not go on '
          'with the screen in this turn. Tell the user what is done and what is '
          'not.',
    ScreenStop.access =>
      'The access to the screen ended, in the settings of the phone or because '
          'the phone ended it. Do not go on with the screen in this turn. Tell '
          'the user what is done and what is not.',
  };

  final ScreenControl screen;

  /// The conversation and its turn.
  final String turn;
  final String? turnId;
  final String agentId;
  final String? sessionId;

  /// How long one call waits for the user to give the phone back.
  final Duration _patience;
  final Clock _clock;
  final AgentChats agentChats;

  /// What the user has read about calls that are asked about, by their id. Null
  /// where the page could not say it.
  final Map<String, ScreenDeal?> deals = {};

  /// Which password of the user a call types where, as they were asked.
  final Map<String, ({ScreenElement field, String text})> secrets = {};

  /// The apps whose note the agent has.
  final Set<String> noted = {};

  /// To whom something may be sent until the turn ends.
  final Set<String> people = {};

  /// The apps the user allowed, with their names.
  final Map<String, String> apps = {};

  /// What the last look showed. Null while something else is in front.
  ScreenPicture? seen;

  /// What is in front instead of one of [apps].
  ScreenView? elsewhere;

  /// Why not even that is known, such as a question of the system.
  String? unseen;

  /// What is in front while it is not for the agent, and null otherwise.
  String? get stranger =>
      seen != null ? null : elsewhere?.appId ?? unseen ?? 'nothing';

  /// Whether [seen] is what became of the last touch.
  bool isStill = false;

  /// The last one of all, for the numbers of what is still there.
  ScreenPicture? _latest;

  /// What the agent knows of the screen.
  ScreenPicture? told;

  /// The page of the points it can name.
  ({int window, int width, int height})? _page;

  /// Ends the session when it is not used.
  Timer? timer;
  bool isOver = false;
  ScreenStop _why = ScreenStop.user;

  /// Whether the user has used the phone since the agent was last told what the
  /// screen shows.
  bool isDisturbed = false;

  /// The user is being asked something.
  bool get isUserAsked => _isUserAsked;
  bool _isUserAsked = false;

  set isUserAsked(bool isAsked) {
    _isUserAsked = isAsked;
    if (isAsked) mayHaveLeft = true;
  }

  /// Whether the user has answered something since the agent was in its app. When
  /// they did that in our own app, it is still in front.
  bool mayHaveLeft = false;

  /// The app the agent has seen last.
  String? get lastApp => _latest?.view.appId;

  /// Whether a call is under way. It lets go of the screen when the user is
  /// asked, because the question waits for that. One that begins waits instead.
  bool isUnderWay = false;

  /// Lets [time] pass, or less when the user stops it.
  Future<void> standBy(Duration time) async {
    final wait = _standBy = Completer<void>();
    final timer = Timer(time, () => _letGo(wait));
    try {
      await wait.future;
    } finally {
      timer.cancel();
    }
  }

  Completer<void>? _standBy;

  static void _letGo(Completer<void>? wait) {
    if (wait != null && !wait.isCompleted) wait.complete();
  }

  /// Everything the control ends with.
  void stopped(ScreenStop why) {
    isOver = true;
    _why = why;
    timer?.cancel();
    _letGo(_standBy);
  }

  String get whyOver => wordsFor(_why);

  void checkNotStopped() {
    if (isOver) throw PhoneToolError(whyOver);
  }

  Future<void> allow(Map<String, String> more) {
    apps.addAll(more);
    return screen.allow(apps.keys.toSet());
  }

  /// Waits until the user is done with the phone.
  Future<void> turnToAct(CancelToken cancel) async {
    if (isUserAsked && isUnderWay) throw const ScreenRests();
    try {
      final wasUsed = await cancel.race(screen.awaitTurn().timeout(_patience));
      isDisturbed |= wasUsed;
    } on TimeoutException {
      checkNotStopped();
      // Whoever still waits there takes the news with it.
      isDisturbed = true;
      throw const PhoneToolError(
        'The user is using the phone themselves, or it waits for them, so '
        'nothing was done. They give it back with Continue on the bar at the '
        'edge of the screen. Tell them, or try again later.',
      );
    }
    checkNotStopped();
  }

  /// Does [work], which can be done twice, and begins again whenever the user
  /// comes between.
  Future<T> undisturbed<T>(
    CancelToken cancel,
    Future<T> Function() work,
  ) async {
    while (true) {
      await turnToAct(cancel);
      try {
        return await cancel.race(work());
      } on ScreenPaused {
        isDisturbed |= !isUserAsked;
      }
    }
  }

  /// Sees what is there now.
  Future<void> look(CancelToken cancel) => _look(cancel, isSettled: false);

  /// Sees what became of the last touch.
  Future<void> settle(CancelToken cancel) async {
    if (!isStill) await _look(cancel, isSettled: true);
  }

  Future<void> _look(CancelToken cancel, {required bool isSettled}) async {
    seen = elsewhere = null;
    final ScreenView view;
    try {
      view = await undisturbed(cancel, () => screen.look(isSettled: isSettled));
    } on PhoneFailed catch (error) {
      checkNotStopped();
      isStill = true;
      unseen = error.message;
      return;
    }
    checkNotStopped();
    isStill = true;
    unseen = null;
    if (view.isAllowed && apps.containsKey(view.appId)) {
      elsewhere = null;
      seen = _latest = ScreenPicture.of(view, before: _latest);
    } else {
      elsewhere = view;
      seen = null;
    }
  }

  /// Waits for an app that opens until it shows something. Pages of the web and
  /// some apps say what is on them only after a while.
  Future<void> arrive(CancelToken cancel, String appId) async {
    isStill = false;
    seen = elsewhere = null;
    var left = const Duration(seconds: 3);
    while (true) {
      await settle(cancel);
      final isThere =
          seen?.view.elements.any((it) => it.isUsable || it.label.isNotEmpty) ??
          false;
      if (isThere || left <= Duration.zero) return;
      left -= await _next(cancel, left);
    }
  }

  /// Follows the screen until [isMet], for [most] at the longest. Returns
  /// whether that came.
  Future<bool> follow(
    CancelToken cancel,
    Duration most,
    bool Function() isMet,
  ) async {
    var left = most;
    while (!isMet()) {
      if (left <= Duration.zero) return false;
      left -= await _next(cancel, left);
    }
    // It was seen on its way, and the rest may still arrive.
    isStill = false;
    return true;
  }

  /// Not every app tells what it changes, so now and then one looks anyway.
  static const Duration _slice = Duration(seconds: 3);

  /// Waits for a change, looks, and returns how much time that took.
  Future<Duration> _next(CancelToken cancel, Duration most) async {
    final slice = most < _slice ? most : _slice;
    final begun = _clock.elapsed();
    final changed = await undisturbed(cancel, () => screen.awaitChange(slice));
    await look(cancel);
    final took = _clock.elapsed() - begun;
    return changed || took > slice ? took : slice;
  }

  /// Whether another page is in front than the one the agent knows.
  bool get isOnNewPage => _page?.window != seen?.view.window;

  /// Whether the phone was turned since then.
  bool get wasTurned => switch ((_page, seen?.view)) {
    (final page?, final view?) =>
      page.width != view.width || page.height != view.height,
    _ => false,
  };

  /// The agent hears now what is on the screen, or with [isPart] a few lines of
  /// it.
  void tell({bool isPart = false}) {
    isDisturbed = false;
    final seen = this.seen;
    if (!isPart || seen == null) told = seen;
    _page = seen == null
        ? null
        : (
            window: seen.view.window,
            width: seen.view.width,
            height: seen.view.height,
          );
  }
}

/// The user has to answer something, and until then the screen is not for
/// agents.
final class ScreenRests implements Exception {
  const ScreenRests();
}
