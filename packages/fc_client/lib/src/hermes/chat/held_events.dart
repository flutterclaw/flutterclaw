import 'package:fc_hermes/fc_hermes.dart';

/// Events of a chat that wait until the rows before them are shown.
final class HeldEvents {
  /// More of them do not wait. The state is asked for again instead.
  static const int _max = 10000;

  /// The state after which [frames] begin. What came before it is of no use.
  HermesSnapshot? get from => _from;
  HermesSnapshot? _from;

  final List<HermesFrame> frames = [];

  bool get isFull => frames.length > _max;

  int? get lastSequence => frames.lastOrNull?.sequence ?? _from?.lastSequence;

  /// Takes the state of the chat. After a second one nothing was lost since the
  /// first, and the events tell the rest.
  void begin(HermesSnapshot from) => _from ??= from;

  void add(HermesFrame frame) {
    if (_from != null) frames.add(frame);
  }

  /// Whether [frame] came after the event with the number [sequence]. Older
  /// servers do not count.
  static bool isAfter(int? sequence, HermesFrame frame) =>
      sequence == null || (frame.sequence ?? sequence + 1) > sequence;
}

/// What can only be done when the events are shown that came before it.
final class Postponed {
  List<({int? after, void Function() action})> _all = [];

  /// Calls [action] after the event with the number [after]. Without a number
  /// it is the last one before the next state of the chat.
  void add(void Function() action, {required int? after}) =>
      _all.add((after: after, action: action));

  /// The state of the chat came after the event with the number [sequence].
  void stateCame(int? sequence) => _all = [
    for (final (:after, :action) in _all)
      (after: after ?? sequence, action: action),
  ];

  /// Everything before [next] is shown, or simply everything.
  void release([HermesFrame? next]) {
    while (_all.isNotEmpty) {
      final (:after, :action) = _all.first;
      final isDue =
          next == null || after != null && HeldEvents.isAfter(after, next);
      if (!isDue) return;
      _all.removeAt(0);
      action();
    }
  }
}
