part of 'event.dart';

/// Events of a session were lost: the server no longer has them, or it
/// restarted. Drop the running turn; a [SessionSnapshotEvent] with messages
/// follows.
///
/// Servers send it too, when they cannot keep up with a client.
final class SessionReplayGapEvent extends HermesEvent {
  const SessionReplayGapEvent({this.latestSequence, this.replayEpoch});

  final int? latestSequence;
  final String? replayEpoch;
}

/// The state of a session at this point of the event stream.
///
/// Made by the connection whenever a session is opened, and again after every
/// reconnect. Everything before it is contained in it, everything after it is
/// newer, so a client that applies events in order cannot miss or repeat
/// anything.
final class SessionSnapshotEvent extends HermesEvent {
  const SessionSnapshotEvent(this.snapshot, {required this.isContinuation});

  final HermesSnapshot snapshot;

  /// Nothing was missed since the last snapshot: keep the messages that are
  /// already loaded and take only the rest of the state. The snapshot then has
  /// no messages.
  final bool isContinuation;
}

/// A session that was open cannot be opened any more, for example because it
/// was deleted. The connection has stopped following it.
final class SessionUnavailableEvent extends HermesEvent {
  const SessionUnavailableEvent(this.reason);

  /// The server's reason, such as `not_found` or `permission_denied`.
  final String reason;
}

/// The server asked for something at this point of the event stream. The
/// connection keeps the request under [requestId] while it is open.
final class SessionRequestEvent extends HermesEvent {
  const SessionRequestEvent(this.requestId);

  final String requestId;
}
