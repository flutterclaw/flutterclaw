import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../web/page_judge.dart' show isAboutMoney;
import 'screen_picture.dart';
import 'screen_session.dart';
import 'screen_step.dart';

/// Where a finger goes. [element] is null for a bare point.
typedef ScreenTarget = ({ScreenElement? element, int x, int y});

/// Finds what a step means on the screen as it is now, and refuses what the
/// user does themselves.
final class ScreenTargets {
  const ScreenTargets(this._control, this._known);

  final ScreenSession _control;

  /// What the agent knew when it made up its mind.
  final ScreenPicture? _known;

  ScreenPicture get _seen => _control.seen!;

  /// What `element` or `find` names, or null without either.
  ScreenElement? element(ScreenStep step, {bool isField = false}) {
    final number = step.args.integer('element', min: 1, max: 1 << 30);
    if (number != null) return _numbered(number);
    final words = step.args.text('find', max: 200);
    return words == null ? null : _called(words, isField: isField);
  }

  ScreenElement _numbered(int number) {
    final now = _seen[number];
    if (now != null) return now;
    throw PhoneToolError(
      _known == null || _known[number] != null
          ? '[$number] is not on the screen any more.'
          : 'There is no element [$number] on the screen.',
    );
  }

  ScreenElement _called(String words, {required bool isField}) {
    final found = _seen.find(words, isField: isField);
    if (found.length == 1) return found.single;
    if (found.isEmpty) {
      throw PhoneToolError(
        'Nothing on the screen ${isField ? 'to write in ' : ''}is called '
        '"${oneLineOf(words, 60)}".',
      );
    }
    final lines = [
      for (final it in found.take(8))
        '${_seen.lineOf(it) ?? '"${oneLineOf(it.label, 60)}"'}'
            ' at ${_seen.placeOf(it)}',
    ];
    throw PhoneToolError(
      '"${oneLineOf(words, 60)}" is there ${found.length} times. Which one?\n'
      '${lines.join('\n')}',
      // The words of the app, which are those of others.
      wasExecuted: true,
    );
  }

  /// Where [step] begins.
  ScreenTarget begin(ScreenStep step) {
    final element = this.element(step);
    if (element != null) return (element: element, x: element.x, y: element.y);
    if (!step.hasPoint) {
      throw const PhoneToolError('Say where: element, find, or x and y.');
    }
    final (x, y) = _point(step, 'x', 'y');
    return (element: null, x: x, y: y);
  }

  /// Where something is moved to.
  (int, int) end(ScreenStep step) {
    final number = step.args.integer('to_element', min: 1, max: 1 << 30);
    if (number == null) return _point(step, 'to_x', 'to_y');
    final element = _numbered(number);
    return (element.x, element.y);
  }

  (int, int) _point(ScreenStep step, String x, String y) {
    if (_control.wasTurned) {
      throw const PhoneToolError(
        'The phone was turned, so the point means something else now.',
      );
    }
    if (_control.isOnNewPage) {
      throw const PhoneToolError(
        'Another page is open than the one you know, so the point means '
        'something else now.',
      );
    }
    final ScreenView(:width, :height) = _seen.view;
    return (_at(step.args, x, width), _at(step.args, y, height));
  }

  static int _at(Arguments args, String name, int size) {
    final given = args.integer(name, min: 0, max: 1000);
    if (given == null) throw PhoneToolError('"$name" is missing.');
    return (given * size ~/ 1000).clamp(0, size - 1);
  }

  /// Throws where a touch of [target] would be about money.
  void refuseMoney(ScreenTarget target) {
    final (:element, :x, :y) = target;
    if (element != null && element.isUsable) {
      _refuse(element);
      if (element.label.isEmpty) _refuseWords(_seen.textsAround(x, y));
      return;
    }
    // A text lies on the button that takes the tap.
    if (element != null) _refuseWords([element.label]);
    refuseMoneyAlong(y, x);
    _refuseWords(_seen.textsAround(x, y));
  }

  /// Some apps pay when a knob is pushed to the side.
  void refuseMoneyAlong(int y, int x, [int? toX]) =>
      _seen.along(y, x, toX).forEach(_refuse);

  /// Enter presses the button of what is being written, wherever that is.
  void refuseMoneyOfEnter() =>
      _seen.view.elements.where((it) => it.isButton).forEach(_refuse);

  static void _refuse(ScreenElement element) {
    _refuseWords(element.inside);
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
}
