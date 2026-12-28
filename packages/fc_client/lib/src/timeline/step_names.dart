import 'tool_facts.dart';

/// Where the next step of a turn is: after which call, and how many steps came
/// since then. All ids of the turn start with the base.
typedef _Place = ({String base, String call, int steps});

/// Names the steps of a turn and the uses of tools in them.
///
/// A name follows from the last call before it, so the same step gets the same
/// id whether it was watched or loaded. What the user says in the middle of the
/// turn changes nothing about that, because it can be missing at first. A name
/// that was given when less was known stays, and what comes after it is named
/// as it was then.
final class StepNames {
  /// The names of a turn that is known from its start.
  StepNames(String base) : _start = (base: base, call: '0', steps: 0);

  /// Something is missing before the first step. The number of the first [row]
  /// tells apart what is known from what will come.
  StepNames.cutOff(String base, {required int? row})
    : _start = (base: base, call: 'row$row', steps: 0);

  /// Goes on where [before] ends.
  StepNames.after(StepNames before) : _start = before._place {
    learn(before);
  }

  /// The names of steps that are written again. The first of them had the id
  /// [first].
  StepNames.again(StepNames other, {String? first})
    : _start = first == null ? other._start : _placeOf(first) {
    learn(other);
  }

  static const String _useMark = ':use';
  static final RegExp _count = RegExp(r'^(.+)\.(\d+)$');
  static final RegExp _counted = RegExp(r'~(.+)\+(\d+)$', dotAll: true);

  final _Place _start;
  late _Place _place = _start;

  /// Names that do not follow from what is before them, by those that would.
  final Map<String, String> _known = {};

  /// How far the turn is.
  String get place => '${_place.base}/${_place.call}';

  String get _nextStep => _place.steps == 0 ? place : '$place.${_place.steps}';

  /// The id of the next use of a tool.
  String get nextUse {
    final id = '$place$_useMark';
    return _known[id] ?? id;
  }

  /// The id of the next use of a tool, which is [callId], when another one has
  /// [nextUse] already.
  String useOf(String callId) => '$place/$callId$_useMark';

  /// The id of the use of a tool of which only the result is here.
  String resultOf(String callId) => '${_place.base}/$callId:result';

  /// Names a step.
  String addStep() {
    if (_known[_nextStep] case final known?) _place = _placeOf(known);
    final id = _nextStep;
    final (:base, :call, :steps) = _place;
    _place = (base: base, call: call, steps: steps + 1);
    return id;
  }

  /// A tool was called, and its use got the name [id]. A call whose own id says
  /// too little is counted from the last one that is unique, so that its name
  /// follows from what is before it.
  void addCall(String callId, String id) {
    if (id != '$place$_useMark') _place = _placeOf(id);
    final (:base, call: before, steps: _) = _place;
    final String call;
    if (isUniqueCall(callId)) {
      call = callId;
    } else if (_counted.firstMatch(before) case final match?) {
      call = '$callId~${match[1]}+${int.parse(match[2]!) + 1}';
    } else {
      call = '$callId~$before+1';
    }
    _place = (base: base, call: call, steps: 0);
  }

  /// The use of a tool that is added next had [id] before.
  void nameNextUse(String id) => _learn('$place$_useMark', id);

  /// The step or the use of a tool that is added next had [id] before. What
  /// comes after it gets the names it had then as well.
  void resume(String id) {
    _learn(id.endsWith(_useMark) ? '$place$_useMark' : _nextStep, id);
    _place = _placeOf(id);
  }

  /// What would be called [next] is [id]. A turn can come to the same place
  /// again when the results of its tools came in another order than the calls,
  /// and then only the last name counts.
  void _learn(String next, String id) {
    if (next == id) {
      _known.remove(next);
    } else {
      _known[next] = id;
    }
  }

  /// Takes the names that [other] has for the same steps.
  void learn(StepNames other) => _known.addAll(other._known);

  static _Place _placeOf(String id) {
    final slash = id.indexOf('/');
    if (slash < 0) return (base: id, call: '0', steps: 0);
    final base = id.substring(0, slash);
    final call = id.substring(slash + 1);
    if (call.endsWith(_useMark)) {
      final end = call.length - _useMark.length;
      return (base: base, call: call.substring(0, end), steps: 0);
    }
    if (_count.firstMatch(call) case final match?) {
      return (base: base, call: match[1]!, steps: int.parse(match[2]!));
    }
    return (base: base, call: call, steps: 0);
  }
}
