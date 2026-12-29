import 'package:fc_runtime/fc_runtime.dart' show ToolResult;

import '../../phone/phone_error.dart';
import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import 'screen_card.dart';
import 'screen_hands.dart';
import 'screen_opening.dart';
import 'screen_report.dart';
import 'screen_session.dart';
import 'screen_step.dart';

/// Does one step or a row of them, and tells once what became of the screen.
///
/// A row ends at the first step that does not work, and whenever something
/// happens that the agent could not know when it planned the rest.
final class ScreenSteps {
  ScreenSteps(this._control, this._request)
    : _report = ScreenReport(_control, _request),
      _hands = ScreenHands(_control, _request, _control.told);

  final ScreenSession _control;
  final ToolRequest _request;
  final ScreenReport _report;
  final ScreenHands _hands;

  /// Besides the time the user takes. A call that lasts longer looks dead.
  static const Duration _budget = Duration(seconds: 150);

  static const String _usedMeanwhile =
      'The user has used the phone meanwhile, so this was not done. Look at '
      'what is there now, and go on from it.';
  static const String _cameBetween =
      'The user touched the screen at that moment. Nobody knows whether this '
      'was done, so it is not done again.';
  static const String asked =
      'The user is being asked something, and the screen rests until they have '
      'answered. The next call waits for that.';

  Future<ToolResult> look() async {
    await _control.look(_request.cancel);
    await _comeBack();
    final args = _request.arguments;
    final offset = args.integer('offset', min: 0, max: 10000) ?? 0;
    final words = args.text('find', max: 200);
    return words == null ? _report.all(offset: offset) : _report.only(words);
  }

  /// One step alone.
  Future<ToolResult> one(ScreenStep step) async {
    try {
      final done = await _do(step);
      if (step.action == 'wait' && done.isTimeUp) {
        return ToolResult(text: done.note!);
      }
      await _control.settle(_request.cancel);
      return await _report.changes(
        note: done.note,
        wasTouched: !done.isRefused && step.isTouch,
        place: _hands.place,
      );
    } on PhoneToolError catch (error) {
      return _failed(error.message, error.wasExecuted);
    } on PhoneFailed catch (error) {
      return _failed(error.message, true);
    }
  }

  Future<ToolResult> _failed(String why, bool wasExecuted) async {
    _control.checkNotStopped();
    // Maybe the agent acts on something it does not know yet.
    await _control.settle(_request.cancel);
    final told = _control.told;
    if (told != null &&
        _control.seen?.outline.changesSince(told.outline) == '') {
      return ToolResult.error(why, wasExecuted: wasExecuted);
    }
    return _report.changes(note: why, isError: true);
  }

  /// All of them, one after the other.
  Future<ToolResult> row(List<ScreenStep> steps) async {
    final begun = _request.clock.elapsed();
    final notes = <String>[];
    var isTouched = false;
    var done = 0;
    String? why;
    var verdict = 'was not done';
    var isFailure = false;
    var isResting = false;
    // Where the agent knows it is. Null once it went somewhere by itself.
    var app = _control.seen?.view.appId;
    for (final step in steps) {
      if (_request.clock.elapsed() - begun > _budget) {
        why = 'This takes too long for one call.';
        break;
      }
      final window = _control.seen?.view.window;
      try {
        if (done > 0 && step.isBlind) await _refuseBlind(window, app);
        final (:note, :isRefused, :isTimeUp) = await _do(step);
        if (isRefused || isTimeUp) {
          why = note;
          if (note == _cameBetween) verdict = 'may be done or not';
          break;
        }
        if (note != null) notes.add('Step ${done + 1}: $note');
        isTouched = step.isTouch;
        done++;
        if (step.leaves || step.knowsPlace) {
          app = step.isKey ? null : _control.seen?.view.appId;
        }
      } on ScreenRests {
        isResting = true;
        break;
      } on PhoneToolError catch (error) {
        why = error.message;
        isFailure = true;
        break;
      } on PhoneFailed catch (error) {
        why = error.message;
        verdict = 'did not work';
        isFailure = true;
        break;
      } on PhoneUnavailable catch (error) {
        // What was done must not be lost with it.
        if (!_control.isOver && done == 0) rethrow;
        why = error.message;
        if (!_control.isOver) {
          verdict = 'did not work';
          isFailure = true;
        }
        break;
      }
    }
    final summary = _summary(steps, done, why, verdict);
    if (_control.isOver) {
      throw PhoneToolError(
        '${_control.whyOver} $summary',
        wasExecuted: done > 0 || _hands.hasActed,
      );
    }
    final note = [summary, ...notes].join('\n');
    if (isResting) return ToolResult(text: '$asked\n$note');
    try {
      await _control.settle(_request.cancel);
      return await _report.changes(
        note: note,
        isError: isFailure && done == 0,
        wasTouched: isTouched && why == null,
        place: _hands.place,
      );
    } on ScreenRests {
      return ToolResult(text: '$asked\n$note');
    }
  }

  static String _summary(
    List<ScreenStep> steps,
    int done,
    String? why,
    String verdict,
  ) {
    if (done == steps.length) return 'All $done steps are done.';
    final left = done + (why == null ? 1 : 2);
    return [
      if (done > 0) 'Done: ${_span(1, done)}.',
      if (why != null)
        'Step ${done + 1} (${steps[done].action}) $verdict: $why',
      if (left <= steps.length) 'Not done: ${_span(left, steps.length)}.',
    ].join('\n');
  }

  static String _span(int from, int to) =>
      from == to ? 'step $from' : 'steps $from to $to';

  /// The agent did not know of a dialog or another app that came up on the way.
  Future<void> _refuseBlind(int? window, String? app) async {
    await _control.settle(_request.cancel);
    final view = _control.seen?.view;
    if (view == null) return;
    if (app != null && view.appId != app) {
      throw const PhoneToolError(
        'Another app came to the front. See first what is there.',
      );
    }
    if (!view.isDialog || view.window == window) return;
    throw const PhoneToolError(
      'Something opened on top of the page. See first what it is.',
    );
  }

  Future<({String? note, bool isRefused, bool isTimeUp})> _do(
    ScreenStep step,
  ) async {
    final cancel = _request.cancel;
    // What is in front may have changed since the agent looked.
    await _control.turnToAct(cancel);
    _control.isUnderWay = true;
    if (_control.isStill || _control.seen == null) {
      await _control.look(cancel);
    } else {
      await _control.settle(cancel);
    }
    await _comeBack();
    cancel.throwIfCancelled();
    ({String? note, bool isRefused, bool isTimeUp}) refused(String note) =>
        (note: note, isRefused: true, isTimeUp: false);
    // Its numbers and points are those of a screen the user has left since.
    // What the user was asked about is compared with the page instead.
    if (_control.isDisturbed && !step.isDeal) {
      _control.told = null;
      return refused(_usedMeanwhile);
    }
    if (step.action == 'wait') return _wait(step);
    if (_control.seen == null && !step.leaves) {
      return refused(ScreenReport.whyUnseen(_control));
    }
    try {
      final note = step.action == 'open_app'
          ? await _open(step)
          : await _hands.act(step);
      return (note: note, isRefused: false, isTimeUp: false);
    } on ScreenPaused {
      if (_control.isUserAsked) throw const ScreenRests();
      _control
        ..isStill = false
        ..told = null;
      return refused(_cameBetween);
    }
  }

  /// Whoever has answered in our own app is still there.
  Future<void> _comeBack() async {
    if (!_control.mayHaveLeft) return;
    _control.mayHaveLeft = false;
    final app = _control.lastApp;
    if (_control.unseen == null || !_control.apps.containsKey(app)) return;
    await _control.undisturbed(
      _request.cancel,
      () => ScreenOpening.openAgain(app!, _control, _request),
    );
    await _control.arrive(_request.cancel, app!);
  }

  Future<String?> _open(ScreenStep step) async {
    final opening = await ScreenOpening.of(_request, step.args);
    final app = opening.found.firstOrNull;
    if (app == null || opening.found.length > 1) {
      throw const PhoneToolError('Name the app to open.');
    }
    if (!_control.apps.containsKey(app.id)) {
      throw PhoneToolError(
        'The user has not allowed ${oneLineOf(app.name, 60)} yet. Use the '
        'action open_app by itself.',
        wasExecuted: true,
      );
    }
    await _control.screen.show(deedOn(_request.say, step.action, null));
    await opening.go(_control, _request);
    return null;
  }

  Future<({String? note, bool isRefused, bool isTimeUp})> _wait(
    ScreenStep step,
  ) async {
    final args = step.args;
    final isAlone = _request.arguments.text('action') == 'wait';
    final seconds =
        args.integer('seconds', min: 1, max: isAlone ? 60 : 30) ?? 10;
    final until = args.text('until', max: 200);
    final gone = args.text('gone', max: 200);
    final stranger = _control.stranger;
    final before = _control.told ?? _control.seen;
    bool isMet() {
      final seen = _control.seen;
      if (seen == null) return _control.stranger != stranger;
      if (until != null) return seen.shows(until);
      if (gone != null) return !seen.shows(gone);
      return stranger != null || seen.words != before?.words;
    }

    await _control.screen.show(deedOn(_request.say, step.action, null));
    final hasCome = await _control.follow(
      _request.cancel,
      Duration(seconds: seconds),
      isMet,
    );
    if (hasCome) return (note: null, isRefused: false, isTimeUp: false);
    if (until == null && gone == null) {
      return (
        note: 'Nothing on the screen changed within $seconds seconds.',
        isRefused: false,
        isTimeUp: true,
      );
    }
    throw PhoneToolError(
      until != null
          ? '"${oneLineOf(until, 60)}" did not come within $seconds seconds.'
          : '"${oneLineOf(gone!, 60)}" was still there after $seconds seconds.',
    );
  }
}
