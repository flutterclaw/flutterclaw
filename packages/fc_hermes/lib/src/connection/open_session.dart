import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../wire/events/event.dart';
import '../wire/frame.dart';
import '../wire/session_cursor.dart';
import '../wire/values/session.dart';

/// A session this client follows, across connections.
final class OpenSession {
  OpenSession({
    required this.id,
    required this.loadMessages,
    this.profile,
    String? liveId,
  }) : liveId = liveId ?? id {
    firstSnapshot.future.ignore();
    synced.future.ignore();
  }

  /// The durable id the app uses.
  final String id;
  final String? profile;

  /// Whether snapshots should carry the messages. Without them the app pages
  /// through the transcript.
  final bool loadMessages;

  /// The id in frames of the current connection.
  String liveId;
  String? subscriptionId;

  /// The version a change must be based on.
  int? revision;
  final SessionCursor cursor = SessionCursor();

  /// A snapshot has been delivered, so events can be applied on top of it.
  bool hasSnapshot = false;

  /// Events were lost: the next snapshot must be a complete one.
  bool hasGap = false;

  /// The transcript was rewritten, so the next snapshot must be a complete one
  /// although no event was lost.
  bool isStale = false;

  /// Frames that arrived while the session is being brought up to date.
  List<HermesFrame>? _held;
  Completer<void>? _released;

  /// Completes when the session follows the current connection.
  Completer<void> synced = Completer();

  final Completer<HermesSnapshot> firstSnapshot = Completer();

  /// One synchronisation at a time.
  final Mutex syncing = Mutex();

  /// Calls that wait for [firstSnapshot].
  int waiting = 0;

  int get generation => cursor.generation ?? 0;

  bool get isHeld => _held != null;

  void hold() => _held ??= [];

  void keep(HermesFrame frame) => _held?.add(frame);

  /// Keeps [frames] that were sent before those that are kept already.
  void keepFirst(List<HermesFrame> frames) => _held?.insertAll(0, frames);

  int get heldCount => _held?.length ?? 0;

  /// Drops those of the first [count] kept frames that belong to another
  /// numbering than [epoch]. The server was asked after they had come, so
  /// theirs is over, and they could never be placed.
  void forgetOthers(int count, String epoch) {
    final frames = _held;
    if (frames == null) return;
    _held = [
      for (final (index, frame) in frames.indexed)
        if (index >= count || (frame.replayEpoch ?? epoch) == epoch) frame,
    ];
  }

  List<HermesFrame> release() {
    final frames = _held ?? const [];
    _held = null;
    _released?.complete();
    _released = null;
    return frames;
  }

  /// Completes when no frame waits any more.
  Future<void> whenReleased() async {
    // It can be held again as soon as the frames are looked at.
    while (_held != null) {
      await (_released ??= Completer()).future;
    }
  }

  /// Requests for this session wait until it is synced again.
  void connectionLost() {
    if (synced.isCompleted) synced = Completer()..future.ignore();
    subscriptionId = null;
    hold();
  }

  void take(HermesSnapshot snapshot) {
    subscriptionId = snapshot.subscriptionId ?? subscriptionId;
    revision = snapshot.revision ?? revision;
    cursor.moveTo(
      sequence: snapshot.lastSequence,
      epoch: snapshot.replayEpoch,
      generation: snapshot.executionGeneration,
    );
    hasSnapshot = true;
    hasGap = false;
    isStale = false;
  }

  /// Learns the numbers that later requests need from an applied frame.
  void observe(HermesFrame frame) {
    switch (frame.event) {
      case SessionInfoEvent(:final info):
        noteRevision(info.revision, info.executionGeneration);
      case SessionUpdatedEvent(:final mutation):
        noteRevision(mutation.revision, mutation.executionGeneration);
      default:
    }
  }

  void noteRevision(int? revision, int? generation) {
    final known = this.revision;
    if (revision != null && (known == null || revision > known)) {
      this.revision = revision;
    }
    if (generation != null) cursor.moveTo(generation: generation);
  }

  void fail(Object error, StackTrace stack) {
    if (!firstSnapshot.isCompleted) firstSnapshot.completeError(error, stack);
    if (!synced.isCompleted) synced.completeError(error, stack);
    _released?.completeError(error, stack);
    _released = null;
  }
}

/// The sessions this client follows and the way of their events to the app.
final class OpenSessions {
  OpenSessions({required this._emit, required this._onLost});

  final void Function(HermesFrame frame) _emit;

  /// Called when the events of a session can no longer be followed while
  /// connected, so that it needs a snapshot.
  final void Function(OpenSession session) _onLost;

  final Map<String, OpenSession> _byId = {};
  final Map<String, String> _idByLiveId = {};

  /// Frames of sessions nobody knows yet, while one is being created: its
  /// first events can overtake the answer that names it.
  List<JsonMap>? _orphans;
  int _creating = 0;

  Iterable<OpenSession> get all => _byId.values;

  OpenSession? operator [](String id) => _byId[id];

  /// The durable id for an id found in a frame.
  String idOf(String wireId) => _idByLiveId[wireId] ?? wireId;

  void add(OpenSession session) {
    _byId[session.id] = session;
    _idByLiveId[session.liveId] = session.id;
  }

  void remove(String id) {
    final session = _byId.remove(id);
    if (session != null) _idByLiveId.remove(session.liveId);
  }

  void relabel(OpenSession session, String liveId) {
    _idByLiveId.remove(session.liveId);
    session.liveId = liveId;
    _idByLiveId[liveId] = session.id;
  }

  /// Applies a snapshot, which may bring another live id.
  void take(OpenSession session, HermesSnapshot snapshot) {
    relabel(session, snapshot.liveId);
    session.take(snapshot);
  }

  void connectionLost() {
    for (final session in _byId.values) {
      session.connectionLost();
    }
    _orphans = null;
    _creating = 0;
  }

  void beginCreating() {
    _creating++;
    _orphans ??= [];
  }

  /// Passes on what was kept back for unknown sessions.
  void endCreating() {
    if (_creating == 0 || --_creating > 0) return;
    final waiting = _orphans ?? const [];
    _orphans = null;
    waiting.forEach(receive);
  }

  /// Takes the `params` of an event notification.
  void receive(JsonMap params) {
    final frame = HermesFrame.decode(params, sessionIdOf: idOf);
    if (frame == null) return;
    final session = _byId[frame.sessionId];
    if (session == null) {
      if (_orphans case final orphans? when frame.sequence != null) {
        orphans.add(params);
      } else {
        _emit(frame);
      }
    } else if (session.isHeld) {
      session.keep(frame);
    } else {
      apply(session, frame);
    }
  }

  /// Passes [frame] on unless it is old. Returns false if nothing that follows
  /// can be placed: at the start of a new numbering, or when the server has
  /// stopped sending because this client was too slow.
  bool apply(OpenSession session, HermesFrame frame) {
    if (frame.event is SessionReplayGapEvent) {
      session.hold();
      _onLost(session);
      return false;
    }
    switch (session.cursor.admit(frame)) {
      case FrameVerdict.accept:
        session.observe(frame);
        _emit(frame);
      case FrameVerdict.duplicate || FrameVerdict.superseded:
        break;
      case FrameVerdict.newEpoch:
        session.hold();
        session.keep(frame);
        _onLost(session);
        return false;
    }
    return true;
  }

  /// Lets the frames through that arrived while [session] was held.
  void release(OpenSession session) {
    final frames = session.release();
    for (var i = 0; i < frames.length; i++) {
      if (apply(session, frames[i])) continue;
      frames.skip(i + 1).forEach(session.keep);
      return;
    }
  }

  /// Marks the place of the request [requestId] among the frames of the session
  /// [id].
  void placeRequest(String id, String requestId) {
    final frame = HermesFrame(
      type: 'session.request',
      sessionId: id,
      event: SessionRequestEvent(requestId),
    );
    final session = _byId[id];
    if (session != null && session.isHeld) {
      session.keep(frame);
    } else {
      _emit(frame);
    }
  }

  void emitLocal(OpenSession session, HermesEvent event, String type) =>
      _emit(HermesFrame(type: type, sessionId: session.id, event: event));

  /// Everything the server needs to repeat what was missed, the session in
  /// front first.
  List<OpenSession> inOrder(String? focused) => [
    ?_byId[focused],
    for (final session in _byId.values)
      if (session.id != focused) session,
  ];

  void close() {
    for (final session in _byId.values) {
      session.fail(
        const CancelledException('The connection was closed'),
        StackTrace.current,
      );
    }
    _byId.clear();
    _idByLiveId.clear();
  }
}
