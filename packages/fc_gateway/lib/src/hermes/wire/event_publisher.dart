import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'path_veil.dart';
import 'question_desk.dart';
import 'session_feed.dart';
import 'session_feeds.dart';
import 'session_reporter.dart';

/// Brings the events of the runtime to the feeds of the sessions they belong
/// to.
final class EventPublisher {
  EventPublisher(this._runtime, this._clock);

  final ClawRuntime _runtime;
  final Clock _clock;
  late final PathVeil veil = PathVeil(_runtime);
  late final SessionFeeds feeds = SessionFeeds(
    veil: veil.call,
    window: () => _runtime.energy.state.limits.textInterval,
  );
  late final QuestionDesk questions = QuestionDesk(
    _runtime,
    _clock,
    feeds.of,
    (feed) => _reporters[feed]?.stamp ?? const {},
  );
  final Expando<SessionReporter> _reporters = Expando();

  /// The feed of the session in [snapshot]. When it is new it starts with that
  /// state, so both must be read in the same step of the event loop.
  SessionFeed open(SessionSnapshot snapshot) {
    final feed = feeds.open(snapshot.session.id);
    _reporters[feed] ??= SessionReporter(
      _runtime,
      feed,
      snapshot,
      paths: veil.stream,
    );
    return feed;
  }

  void publish(RuntimeEvent event) {
    if (event is CatalogChanged && event.catalog == Catalog.agents) {
      veil.refresh();
    }
    final sessionId = event.sessionId;
    if (sessionId == null) return;
    for (final feed in feeds.of(sessionId).toList()) {
      _reporters[feed]?.report(event);
    }
    switch (event) {
      case PromptOpened(:final prompt):
        questions.opened(prompt);
      case PromptSettled():
        questions.settled(event);
      case SessionMutated(:final receipt):
        _followed(receipt);
      default:
        break;
    }
    feeds.trim();
  }

  void _followed(MutationReceipt receipt) {
    switch (receipt.change) {
      case ResetSession():
        if (receipt.targetSessionId case final target?) {
          if (target != receipt.sessionId) {
            feeds.moved(from: receipt.sessionId, to: target);
          }
        }
      case DeleteSession():
        for (final id in receipt.deletedIds) {
          feeds.remove(id);
        }
      default:
        break;
    }
  }

  void close() {
    feeds.close();
    questions.close();
  }
}
