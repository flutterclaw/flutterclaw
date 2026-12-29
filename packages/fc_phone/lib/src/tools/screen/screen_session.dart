import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/everyday.dart';
import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/secrets.dart';
import '../web/page_judge.dart' show isAboutMoney;
import 'protected_apps.dart';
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
    this._pace = 1,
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

  /// Multiplies the times to wait for the screen.
  final double _pace;

  /// How long one call waits for the user to give the phone back.
  final Duration _patience;

  /// The apps the user allowed.
  final Set<String> apps = {};
  ScreenPicture? seen;

  /// What is in front instead of one of [apps].
  ScreenView? elsewhere;

  /// The screen the last picture was taken of, and the pixels of the picture
  /// for each of its own.
  ({int width, int height, double scale})? _pictured;

  /// Ends the session when it is not used.
  Timer? timer;
  bool isOver = false;
  ScreenStop _why = ScreenStop.user;

  /// Whether the user has used the phone since the agent was last told what the
  /// screen shows.
  bool isDisturbed = false;

  /// Everything the control ends with.
  void stopped(ScreenStop why) {
    isOver = true;
    _why = why;
    timer?.cancel();
  }

  void checkNotStopped() {
    if (isOver) throw PhoneToolError(wordsFor(_why));
  }

  /// Waits until the user is done with the phone.
  Future<void> turnToAct(CancelToken cancel) async {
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
        return await work();
      } on ScreenPaused {
        isDisturbed = true;
      }
    }
  }

  Future<void> swipe(Arguments args) {
    final (x, y) = _point(args, 'x', 'y');
    final (toX, toY) = _point(args, 'to_x', 'to_y');
    // Apps take a very short one for a tap.
    final least = seen!.view.width ~/ 15;
    if ((toX - x).abs() < least && (toY - y).abs() < least) {
      throw const PhoneToolError('That is too short to be a swipe.');
    }
    return _swipe(x, y, toX, toY);
  }

  Future<void> _swipe(int x, int y, int toX, int toY) {
    // Some apps pay when a knob is pushed to the side.
    if ((toX - x).abs() > (toY - y).abs()) {
      seen!.atHeight(y).forEach(_refuseMoney);
    }
    return screen.swipe(fromX: x, fromY: y, toX: toX, toY: toY);
  }

  /// The element the model means, as it is now.
  ScreenElement? _element(Arguments args, ScreenPicture? before) {
    final number = args.integer('element', min: 1, max: 1 << 30);
    if (number == null) return null;
    final now = seen![number];
    if (now != null) return now;
    throw PhoneToolError(
      before == null || before[number] != null
          ? '[$number] is not on the screen any more. The action look shows '
                'what is there.'
          : 'There is no element [$number] on the screen.',
    );
  }

  Future<void> tap(
    Arguments args,
    ScreenPicture? before, {
    required bool isLong,
  }) async {
    final element = _element(args, before);
    if (element == null) {
      final (x, y) = _point(args, 'x', 'y');
      seen!.atHeight(y).forEach(_refuseMoney);
      _refuseWords(seen!.textsAround(x, y));
      await screen.tap(x, y, isLong: isLong);
      return;
    }
    _refuseMoney(element);
    if (element.label.isEmpty) {
      _refuseWords(seen!.textsAround(element.x, element.y));
    }
    await screen.tapElement(element.id, isLong: isLong);
  }

  static void _refuseMoney(ScreenElement element) {
    final label = element.label;
    // Rows of a list may have a price; only a button with one takes the money.
    if (label.length > 80 || !isAboutMoney(label, orAmount: element.isButton)) {
      return;
    }
    throw const PhoneToolError(_money);
  }

  /// Without the words of the app: this text counts as ours.
  static const String _money =
      'What is there is about money. The user does that themselves: tell them '
      'that everything else is ready.';

  /// Refuses because of [texts] that stand on something without a name.
  static void _refuseWords(Iterable<String> texts) {
    for (final text in texts) {
      if (text.length <= 40 && isAboutMoney(text, orAmount: false)) {
        throw const PhoneToolError(_money);
      }
    }
  }

  Future<void> type(Arguments args, ScreenPicture? before) async {
    final text = args.text('text', max: 10000, mayBeEmpty: true);
    if (text == null) throw const PhoneToolError('"text" is missing.');
    final element =
        _element(args, before) ??
        (throw const PhoneToolError('"element" is missing.'));
    if (element.isSecret || isCardNumber(text)) {
      throw const PhoneToolError(
        'The user types passwords, codes and card numbers themselves.',
      );
    }
    if (!element.isEditable) {
      throw const PhoneToolError('Nothing can be written there.');
    }
    await screen.type(element.id, text);
  }

  Future<void> scroll(Arguments args, ScreenPicture? before) async {
    final direction = args.choice('direction', const [
      'down',
      'up',
      'left',
      'right',
    ]);
    final view = seen!.view;
    final element = _element(args, before);
    final x = element?.x ?? view.width ~/ 2;
    final y = element?.y ?? view.height ~/ 2;
    // Not from the edges, where the system has gestures of its own.
    final top = view.height ~/ 4;
    final bottom = view.height * 3 ~/ 4;
    final left = view.width ~/ 6;
    final right = view.width * 5 ~/ 6;
    final (fromX, fromY, toX, toY) = switch (direction) {
      'down' => (x, bottom, x, top),
      'up' => (x, top, x, bottom),
      'left' => (left, y, right, y),
      _ => (right, y, left, y),
    };
    await _swipe(fromX, fromY, toX, toY);
  }

  /// Enter presses the button of what is being written, wherever that is.
  Future<void> press(ScreenKey key) {
    if (key == ScreenKey.enter) {
      seen!.view.elements.where((it) => it.isButton).forEach(_refuseMoney);
    }
    return screen.press(key);
  }

  void pictured(ScreenView view, {required int? width}) => _pictured = (
    width: view.width,
    height: view.height,
    scale: width == null ? 1 : width / view.width,
  );

  /// A point of the last picture, on the screen.
  (int, int) _point(Arguments args, String x, String y) {
    final ScreenView(:width, :height) = seen!.view;
    final picture = _pictured;
    if (picture != null &&
        (picture.width != width || picture.height != height)) {
      throw const PhoneToolError(
        'The phone was turned after the last picture. Look again with picture.',
      );
    }
    return (_at(args, x, width), _at(args, y, height));
  }

  int _at(Arguments args, String name, int end) {
    final given = args.integer(name, min: 0, max: 100000);
    if (given == null) throw PhoneToolError('"$name" is missing.');
    final at = (given / (_pictured?.scale ?? 1)).round();
    if (at < end) return at;
    throw PhoneToolError('"$name" is outside of the screen.');
  }

  void take(ScreenView view) => seen = ScreenPicture.of(view, before: seen);

  /// Waits until the app is in front, for a few seconds.
  Future<void> arrive(CancelToken cancel, PhoneApp app) async {
    for (final wait in const [300, 500, 800, 1200, 2000]) {
      await cancel.delay(_paced(wait));
      checkNotStopped();
      final view = await screen.look();
      if (view.appId != app.id) continue;
      take(view);
      await settle(cancel);
      return;
    }
  }

  /// Looks until the screen shows something else, for [seconds] at most.
  Future<bool> change(CancelToken cancel, int seconds) async {
    final before = _textOf(seen);
    for (var i = 0; i < seconds * 2; i++) {
      await cancel.delay(_paced(500));
      checkNotStopped();
      final view = await screen.look();
      if (!apps.contains(view.appId)) {
        seen = null;
        elsewhere = view;
        return true;
      }
      elsewhere = null;
      take(view);
      if (_textOf(seen) != before) return true;
    }
    return false;
  }

  static String? _textOf(ScreenPicture? picture) =>
      picture?.outline.lines.join('\n');

  /// Looks until two looks in a row show the same, for about two seconds.
  Future<void> settle(CancelToken cancel) async {
    String? last;
    for (final wait in const [150, 250, 400, 600, 800]) {
      await cancel.delay(_paced(wait));
      checkNotStopped();
      final view = await screen.look();
      if (!apps.contains(view.appId)) {
        seen = null;
        elsewhere = view;
        return;
      }
      elsewhere = null;
      take(view);
      final text = _textOf(seen);
      if (text == last) return;
      last = text;
    }
  }

  Duration _paced(int milliseconds) =>
      Duration(microseconds: (milliseconds * 1000 * _pace).round());

  /// What the agent hears about the screen, after [note].
  ToolResult show({ScreenPicture? before, String? note}) {
    checkNotStopped();
    isDisturbed = false;
    final said = _shown(before);
    return note == null ? said : ToolResult(text: '$note\n${said.text}');
  }

  ToolResult _shown(ScreenPicture? before) {
    final seen = this.seen;
    if (seen == null) {
      final view = elsewhere;
      return ToolResult(
        text: view == null
            ? 'The app did not come to the front. Look again in a moment.'
            : tellElsewhere(view),
      );
    }
    final changes = before == null || before.view.appId != seen.view.appId
        ? null
        : seen.outline.changesSince(before.outline);
    return ToolResult(
      text: switch (changes) {
        null => texts(seen.outline.part()),
        '' => 'Nothing on the screen changed.',
        _ => 'What changed on the screen:\n$changes',
      },
    );
  }

  String texts(String lines) => 'In ${oneLineOf(seen!.view.app, 60)}:\n$lines';

  static String tellElsewhere(ScreenView view) {
    final name = oneLineOf(view.app, 60);
    final reason = reasonToProtect(view.appId);
    return reason == null
        ? 'Now $name is in front, which the user has not allowed, so it is not '
              'shown. Press back, or use open_app if you need it.'
        : 'Now $name is in front. It is not for agents: $reason. Press back, or '
              'let the user finish there.';
  }
}
