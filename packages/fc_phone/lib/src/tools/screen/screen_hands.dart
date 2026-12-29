import 'package:fc_core/fc_core.dart' show CancelToken;

import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/secrets.dart';
import 'screen_card.dart';
import 'screen_deal.dart';
import 'screen_picture.dart';
import 'screen_session.dart';
import 'screen_shade.dart';
import 'screen_step.dart';
import 'screen_target.dart';

/// Touches, types and scrolls. Each step sees the screen as it is.
final class ScreenHands {
  ScreenHands(this._control, this._request, ScreenPicture? known)
    : _targets = ScreenTargets(_control, known);

  final ScreenSession _control;
  final ToolRequest _request;
  final ScreenTargets _targets;

  /// Where the last tap went, for the case that nothing came of it.
  String? place;

  /// Whether anything was touched, or may have been.
  bool hasActed = false;

  ScreenControl get _screen => _control.screen;
  CancelToken get _cancel => _request.cancel;

  /// Does [step] and returns what the agent has to know besides the screen.
  Future<String?> act(ScreenStep step) async {
    place = null;
    return switch (step.action) {
      'tap' => _tap(step),
      'long_press' => _tap(step, isLong: true),
      'double_tap' => _doubleTap(step),
      'type' => _type(step),
      'scroll' => _scroll(step),
      'swipe' => _move(step, hold: 0, duration: 300),
      'drag' => _move(step, hold: 600, duration: 800),
      'pinch' => _pinch(step),
      'send' => _close(step, ScreenDealKind.send),
      'pay' => _close(step, ScreenDealKind.pay),
      'confirm' => _close(step, ScreenDealKind.confirm),
      'type_secret' => _typeSecret(step),
      _ => _press(step.key, step),
    };
  }

  /// Tells whoever watches what comes next.
  Future<void> _touching(ScreenStep step, [ScreenElement? element]) async {
    await _screen.show(deedOn(_request.say, step.action, element));
    _cancel.throwIfCancelled();
    _control
      ..checkNotStopped()
      ..isStill = false;
    hasActed = true;
  }

  Future<String?> _tap(ScreenStep step, {bool isLong = false}) async {
    final target = _targets.begin(step);
    _targets.refuseDeal(target);
    final (:element, :x, :y) = target;
    await _touching(step, element);
    if (element == null) {
      await _screen.touch([
        ScreenFinger(x, y, duration: Duration(milliseconds: isLong ? 700 : 60)),
      ]);
      return null;
    }
    if (element.width > 0) place = _control.seen!.placeOf(element);
    await _screen.tapElement(element.id, isLong: isLong);
    return null;
  }

  /// Presses the button the user was asked about, if the page still says what
  /// they have read.
  Future<String?> _close(ScreenStep step, ScreenDealKind kind) async {
    final callId = _request.context.callId;
    final wasAsked = _control.deals.containsKey(callId);
    final read = _control.deals.remove(callId);
    final deal = dealIn(kind, _control.seen!, _targets, step);
    // Without a question the user has allowed this for good.
    if (wasAsked && (read == null || !read.isSame(deal))) {
      throw const PhoneToolError(
        'The page says something else than when the user was asked, so nothing '
        'was pressed. See what is there now, and ask again if it is still right.',
      );
    }
    final element = _targets.element(step)!;
    await _touching(step, element);
    if (element.width > 0) place = _control.seen!.placeOf(element);
    await _screen.tapElement(element.id);
    if (kind == ScreenDealKind.send && !_control.agentChats.isIn(deal)) {
      if (deal.target case final target?) _control.people.add(target);
    }
    return null;
  }

  /// What the button that [step] names would do.
  static ScreenDeal dealIn(
    ScreenDealKind kind,
    ScreenPicture seen,
    ScreenTargets targets,
    ScreenStep step,
  ) {
    final element = targets.element(step);
    if (element == null) {
      throw const PhoneToolError('Say which button, with element or find.');
    }
    // Sending can be allowed for good, and the others never.
    if (kind != ScreenDealKind.pay) {
      targets.refuseMore(element, isConfirmed: kind == ScreenDealKind.confirm);
    }
    return ScreenDeal.of(kind, seen, element);
  }

  Future<String?> _doubleTap(ScreenStep step) async {
    final target = _targets.begin(step);
    _targets.refuseDeal(target);
    await _touching(step, target.element);
    await _screen.touch([
      ScreenFinger(target.x, target.y),
      ScreenFinger(
        target.x,
        target.y,
        start: const Duration(milliseconds: 160),
      ),
    ]);
    return null;
  }

  Future<String?> _type(ScreenStep step) async {
    final args = step.args;
    final text = args.text('text', max: 10000, mayBeEmpty: true);
    if (text == null) throw const PhoneToolError('"text" is missing.');
    final isAdded = args.flag('append') ?? false;
    final field = _targets.element(step, isField: true) ?? _selected();
    final whole = isAdded ? '${field.text ?? ''}$text' : text;
    if (field.isSecret || isCardNumber(text) || isCardNumber(whole)) {
      throw const PhoneToolError(
        'The user types passwords, codes and card numbers themselves. When they '
        'have given you one in a message for this, use the action type_secret.',
      );
    }
    if (!field.isEditable) {
      throw const PhoneToolError('Nothing can be written there.');
    }
    await _touching(step, field);
    final isShown = await _screen.type(field.id, text, isAdded: isAdded);
    if (args.flag('enter') ?? false) {
      // The button that Enter presses can be there only now.
      await _control.settle(_cancel);
      if (_control.seen == null || _control.isDisturbed) {
        return 'Enter was not pressed, because something came between.';
      }
      await _press(ScreenKey.enter, step);
    }
    return isShown ? null : 'The field does not show the text as you wrote it.';
  }

  /// Types what the user wrote in a message, into the field they were asked
  /// about. What comes back never has it.
  Future<String?> _typeSecret(ScreenStep step) async {
    final asked = _control.secrets.remove(_request.context.callId);
    final (:field, :text) = secretIn(_control.seen!, _targets, step);
    if (asked == null ||
        asked.text != text ||
        asked.field.label != field.label ||
        asked.field.resource != field.resource) {
      throw const PhoneToolError(
        'This is another field than the one the user was asked about, so nothing '
        'was typed. Ask again if it is still right.',
      );
    }
    await _touching(step, field);
    await _screen.type(field.id, text, isSecret: true);
    return 'It was typed. Whether it is right shows only when it is used.';
  }

  /// The field that [step] names and what the runtime found for it.
  static ({ScreenElement field, String text}) secretIn(
    ScreenPicture seen,
    ScreenTargets targets,
    ScreenStep step,
  ) {
    final field = targets.element(step, isField: true);
    if (field == null) {
      throw const PhoneToolError('Say which field, with element or find.');
    }
    if (!field.isEditable) {
      throw const PhoneToolError('Nothing can be written there.');
    }
    final text = step.args.text('secret', max: 200);
    if (text == null) {
      throw const PhoneToolError(
        'These words are in no message of the user. Give in after the words that '
        'stand right before the password, and in before those behind it when it '
        'has blanks. Never write the password itself.',
      );
    }
    return (field: field, text: text);
  }

  ScreenElement _selected() =>
      _control.seen!.view.elements
          .where((it) => it.isFocused && it.isEditable)
          .firstOrNull ??
      (throw const PhoneToolError(
        'No field is selected. Say which one with element or find.',
      ));

  Future<String?> _press(ScreenKey key, ScreenStep step) async {
    if (key.isOfShade && !_control.apps.containsKey(screenShade.id)) {
      throw const PhoneToolError(
        'Use open_app with the app "Notifications" first, so that the user can '
        'allow it.',
      );
    }
    if (key == ScreenKey.enter && _control.seen != null) {
      _targets.refuseDealOfEnter();
    }
    await _touching(step);
    await _screen.press(key);
    return null;
  }

  Future<String?> _move(
    ScreenStep step, {
    required int hold,
    required int duration,
  }) async {
    final target = _targets.begin(step);
    final (:element, :x, :y) = target;
    final (toX, toY) = _targets.end(step);
    // Apps take a very short one for a tap.
    final least = _control.seen!.view.width ~/ 15;
    if ((toX - x).abs() < least && (toY - y).abs() < least) {
      throw const PhoneToolError('That is too short to be a swipe.');
    }
    if ((toX - x).abs() > (toY - y).abs()) {
      _targets.refuseDealAlong(y, x, toX);
    }
    // Some buttons want to be held, which is how something is picked up.
    if (hold > 0) _targets.refuseDeal(target);
    _targets.refuseDealWithin(x, y, toX, toY);
    await _touching(step, element);
    await _screen.touch([
      ScreenFinger(
        x,
        y,
        toX: toX,
        toY: toY,
        hold: Duration(milliseconds: hold),
        duration: Duration(
          milliseconds:
              step.args.integer('duration', min: 50, max: 5000) ?? duration,
        ),
      ),
    ]);
    return null;
  }

  Future<String?> _pinch(ScreenStep step) async {
    final isIn = step.args.choice('zoom', const ['in', 'out']) == 'in';
    final ScreenView(:width, :height) = _control.seen!.view;
    final target = step.hasTarget || step.hasPoint
        ? _targets.begin(step)
        : (element: null, x: width ~/ 2, y: height ~/ 2);
    // As far as there is room on both sides, and never beyond the edge.
    final far = [
      width ~/ 3,
      target.x - width ~/ 30,
      width - width ~/ 30 - target.x,
    ].reduce((a, b) => a < b ? a : b);
    final near = width ~/ 20;
    if (far <= near) {
      throw const PhoneToolError('There is no room for two fingers there.');
    }
    _targets.refuseDealAlong(target.y, target.x - far, target.x + far);
    await _touching(step, target.element);
    final (from, to) = isIn ? (near, far) : (far, near);
    await _screen.touch([
      for (final side in const [-1, 1])
        ScreenFinger(
          target.x + side * from,
          target.y,
          toX: target.x + side * to,
          toY: target.y,
          duration: const Duration(milliseconds: 500),
        ),
    ]);
    return null;
  }

  Future<String?> _scroll(ScreenStep step) async {
    final args = step.args;
    final direction = ScreenDirection.values.byName(
      args.choice('direction', const ['down', 'up', 'left', 'right'], 'down'),
    );
    final until = args.text('until', max: 200);
    final most =
        args.integer('times', min: 1, max: 15) ?? (until == null ? 1 : 15);
    bool isFound() => until != null && _control.seen!.shows(until);
    if (isFound()) return '"${oneLineOf(until!, 60)}" was there already.';
    for (var i = 1; i <= most; i++) {
      final before = _control.seen!;
      final hasMoved = await _scrollOnce(step, direction);
      await _control.settle(_cancel);
      if (_control.seen == null || _control.isDisturbed) return null;
      if (isFound()) return null;
      final isAtEnd =
          !hasMoved ||
          _control.seen!.outline.changesSince(before.outline) == '';
      if (isAtEnd && (until != null || !hasMoved)) {
        if (until == null) return 'The list ends here.';
        throw PhoneToolError(
          '"${oneLineOf(until, 60)}" is not there: the list ends here.',
        );
      }
    }
    if (until == null) return null;
    throw PhoneToolError(
      '"${oneLineOf(until, 60)}" did not come after $most times.',
    );
  }

  /// Returns whether there was more to see.
  Future<bool> _scrollOnce(ScreenStep step, ScreenDirection direction) async {
    final ScreenView(:width, :height) = _control.seen!.view;
    // After the first time it can be gone, and the list is still the same.
    final element = step.hasTarget ? _elementOrNull(step) : null;
    final x = element?.x ?? width ~/ 2;
    final y = element?.y ?? height ~/ 2;
    final isSideways =
        direction == ScreenDirection.left || direction == ScreenDirection.right;
    // Not from the edges, where the system has gestures of its own.
    final (left, right) = (width ~/ 6, width * 5 ~/ 6);
    final (top, bottom) = (height ~/ 4, height * 3 ~/ 4);
    if (isSideways) _targets.refuseDealAlong(y, left, right);
    await _touching(step);
    switch (await _screen.scroll(direction, element: element?.id)) {
      case ScreenScroll.moved:
        return true;
      case ScreenScroll.atEnd:
        return false;
      case ScreenScroll.impossible:
    }
    await _screen.touch([
      switch (direction) {
        ScreenDirection.down => ScreenFinger(
          x,
          bottom,
          toX: x,
          toY: top,
          duration: _flick,
        ),
        ScreenDirection.up => ScreenFinger(
          x,
          top,
          toX: x,
          toY: bottom,
          duration: _flick,
        ),
        ScreenDirection.left => ScreenFinger(
          left,
          y,
          toX: right,
          toY: y,
          duration: _flick,
        ),
        ScreenDirection.right => ScreenFinger(
          right,
          y,
          toX: left,
          toY: y,
          duration: _flick,
        ),
      },
    ]);
    return true;
  }

  static const Duration _flick = Duration(milliseconds: 300);

  bool _hasScrolled = false;

  ScreenElement? _elementOrNull(ScreenStep step) {
    try {
      return _targets.element(step);
    } on PhoneToolError {
      if (!_hasScrolled) rethrow;
      return null;
    } finally {
      _hasScrolled = true;
    }
  }
}
