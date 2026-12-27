import 'package:fc_hermes/fc_hermes.dart';

/// Events of a chat that have to wait until the rows before them are shown, and
/// what has to wait for these events.
final class HeldEvents {
  HeldEvents();

  /// Begins again after events were lost. What was [postponed] still waits.
  HeldEvents.after(HeldEvents? lost) {
    _postponed.addAll(lost?._postponed ?? const []);
  }

  /// More of them do not wait. The state is asked for again instead.
  static const int _max = 10000;

  /// The state after which [frames] begin. What came before it is of no use.
  HermesSnapshot? get from => _from;
  HermesSnapshot? _from;

  final List<HermesFrame> frames = [];
  final List<({int? after, void Function() action})> _postponed = [];

  bool get isFull => frames.length > _max;

  /// Takes the state of the chat. After a second one nothing was lost since the
  /// first, and the events tell the rest.
  void begin(HermesSnapshot from) => _from ??= from;

  void add(HermesFrame frame) {
    if (_from != null) frames.add(frame);
  }

  /// Calls [action] when the last event that has come until now is shown.
  void postpone(void Function() action) => _postponed.add((
    after: frames.lastOrNull?.sequence ?? _from?.lastSequence,
    action: action,
  ));

  /// Calls what does not wait for [next] or anything behind it. Without one
  /// everything is shown.
  void release([HermesFrame? next]) {
    while (_postponed.isNotEmpty) {
      final (:after, :action) = _postponed.first;
      if (next != null && !isAfter(after ?? _from?.lastSequence, next)) return;
      _postponed.removeAt(0);
      action();
    }
  }

  /// Whether [frame] came after the event with the number [sequence]. Older
  /// servers do not count.
  static bool isAfter(int? sequence, HermesFrame frame) =>
      sequence == null || (frame.sequence ?? sequence + 1) > sequence;
}
