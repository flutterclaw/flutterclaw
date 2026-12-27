import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:test/test.dart';

/// Everything a chat has said about its only request, one after the other. What
/// is right in the end must not have been wrong for a moment before.
final class ToldAsk {
  ToldAsk(ChatHandle chat) {
    _look(chat.timeline.value);
    final subscription = chat.timeline.changes.listen(_look);
    addTearDown(subscription.cancel);
  }

  final List<String> states = [];

  /// The same without the time that an answer needs, which can be too short to
  /// see.
  List<String> get ends {
    final ends = <String>[];
    for (final state in states.where((state) => state != 'sending')) {
      if (ends.lastOrNull != state) ends.add(state);
    }
    return ends;
  }

  void _look(Timeline timeline) {
    for (final item in timeline.items.whereType<AskItem>()) {
      final state = describe(item.state);
      if (states.isEmpty || states.last != state) states.add(state);
    }
  }

  static String describe(AskState state) => switch (state) {
    AskOpen() => 'open',
    AskAnswering() => 'sending',
    AskAnswered(by: '', choice: null) => 'answered elsewhere',
    AskAnswered(:final choice, :final answers, :final by) => [
      choice?.name ?? answers?.values.join(' and ') ?? 'skipped',
      if (by != null) 'by $by',
    ].join(' '),
    AskOver(wasWithdrawn: true) => 'not needed',
    AskOver() => 'expired',
  };
}
