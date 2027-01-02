import 'package:flutter/widgets.dart';

/// A place in a conversation: a message, and how far below the top bar it began.
@immutable
final class FcReadingPlace {
  const FcReadingPlace(this.id, {this.offset = 0});

  final String id;

  /// May be negative: then the message is cut at the top.
  final double offset;

  @override
  bool operator ==(Object other) =>
      other is FcReadingPlace && other.id == id && other.offset == offset;

  @override
  int get hashCode => Object.hash(id, offset);

  @override
  String toString() => 'FcReadingPlace($id, $offset)';
}

/// What a controller can ask of the list it belongs to.
abstract interface class TranscriptActions {
  bool get atEnd;
  int get unseen;
  FcReadingPlace? get place;
  Map<Object, Object> get memory;
  void toEnd({required bool animate});
  void show(FcReadingPlace place);
}

/// Moves the conversation shown by an `FcTranscript` and tells where it is.
///
/// Notifies after a frame in which [atEnd] or [unseen] changed.
final class FcTranscriptController extends ChangeNotifier {
  FcTranscriptController({this.initialPlace});

  /// Where the conversation opens. The end without one. For the first unread
  /// message, or for what [place] returned when it was left.
  final FcReadingPlace? initialPlace;

  TranscriptActions? _actions;

  /// Whether the end is visible, or as good as visible.
  bool get atEnd => _actions?.atEnd ?? true;

  /// How many messages were added since the reader left the end.
  int get unseen => _actions?.unseen ?? 0;

  /// What is being read, or null at the end.
  FcReadingPlace? get place => _actions?.place;

  /// See `FcTranscript.memoryOf`.
  Map<Object, Object> get memory => _actions?.memory ?? const {};

  /// Goes to the end and stays there. Call this when the user sends something.
  void toEnd({bool animate = true}) => _actions?.toEnd(animate: animate);

  /// Goes to a message, for example one that was found by a search.
  void show(String id) => _actions?.show(FcReadingPlace(id));

  /// For the list only.
  void attach(TranscriptActions actions) => _actions = actions;

  /// For the list only.
  void detach(TranscriptActions actions) {
    if (_actions == actions) _actions = null;
  }

  /// For the list only.
  void changed() => notifyListeners();
}
