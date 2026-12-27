import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/trouble.dart';
import '../../timeline/catch_up.dart';
import '../../timeline/row_facts.dart';
import '../../timeline/timeline_book.dart';
import '../line.dart';
import '../session_leases.dart';
import 'chat_facts.dart';
import 'event_log.dart';
import 'older_pages.dart';
import 'transcript.dart';

/// The chat that a [ChatSync] works for.
abstract interface class SyncedChat {
  TimelineBook get book;

  /// The machine works on it, as far as it has said.
  bool get isRunning;

  /// Takes what runs and what waits in line, before rows and events are shown
  /// that need to know it.
  void takeState(HermesSnapshot snapshot);

  /// Applies an event. Unless it [isNews], the state that was taken is newer,
  /// and only what it says about the conversation counts.
  void takeEvent(HermesFrame frame, {bool isNews});

  /// Everything up to [snapshot] is shown. Takes what waits for the user.
  void takeOpenAsks(HermesSnapshot snapshot);

  /// Everything is shown. Takes the requests on the socket that came before
  /// somebody looked at the chat.
  void takeOpenRequests();

  /// The end of the chat is shown as the machine has it stored.
  void endWasRead();

  /// Something in the [ChatSync] changed that the chat shows.
  void syncChanged();
}

/// Brings a chat up to date with the machine and keeps it there.
///
/// Rows come over REST and events over the socket, and neither knows what the
/// other has told already. So rows are only shown together with every event
/// that was sent before they were read: after rows have come, something is asked
/// for on the socket, and what follows holds still until that answer is here.
final class ChatSync {
  ChatSync(
    this._chat,
    this._line, {
    required this.sessionId,
    required this._profile,
    RetryBackoff? backoff,
  }) : _backoff = backoff ?? RetryBackoff() {
    _transcript = Transcript(_line, sessionId: sessionId, profile: _profile);
    _log = EventLog(_line, sessionId: sessionId, profile: _profile);
    pages = OlderPages(_transcript, _chat.book);
  }

  static final Logger _logger = Logger('fc.client.hermes.chat');

  /// More events do not wait for rows. The state is asked for again instead.
  static const int _maxHeld = 10000;

  static const int _maxRetries = 6;

  /// The end of a turn is told in several events. Rows are read once for all of
  /// them.
  static const Duration _pause = Duration(milliseconds: 40);

  final SyncedChat _chat;
  final HermesLine _line;
  final String sessionId;
  final String _profile;
  final RetryBackoff _backoff;
  late final Transcript _transcript;
  late final EventLog _log;
  late final OlderPages pages;

  /// One reader of rows at a time.
  final Mutex _reading = Mutex();

  SessionLease? _lease;

  /// Events that wait for the rows before them. Null while they are applied as
  /// they come.
  List<HermesFrame>? _held = [];

  /// The state after which [_held] begins. What comes before it is of no use.
  HermesSnapshot? _from;

  /// The machine has rows that are not shown.
  bool _needsRows = false;
  bool _isWorking = false;

  /// Starts the next work.
  Timer? _next;
  int _failures = 0;
  bool _isClosed = false;

  /// How often the machine has changed the chat, and how often it had when the
  /// rows were read. Older servers do not count.
  int? _revision;
  int? _readRevision;

  bool isLoadingOlder = false;

  /// What is shown is what the machine has.
  bool isCurrent = false;

  /// The machine does not have the chat any more.
  bool isGone = false;
  Trouble? trouble;

  /// Events are shown as they come.
  bool get isFollowing => _held == null;

  bool get _isConnected => _line.connection.state is HermesConnected;

  // Following the session.

  /// Follows the session until [close], as soon as there is a connection.
  void _follow() {
    if (_lease != null || _isClosed || !_isConnected) return;
    _startOver();
    final lease = _lease = _line.leases.hold(sessionId, profile: _profile);
    unawaited(
      lease.snapshot.then<void>(
        (_) {},
        onError: (Object error) {
          if (!identical(_lease, lease)) return;
          _lease = null;
          _failed(error);
        },
      ),
    );
  }

  void connectionChanged(HermesConnectionState state) {
    if (_isClosed) return;
    switch (state) {
      case HermesConnected():
        if (!isCurrent) trouble = null;
        retry();
      case HermesRetrying(:final failure) || HermesBlocked(:final failure):
        if (!isCurrent) trouble = _line.troubleOf(failure);
      case HermesWaitingForNetwork():
        if (!isCurrent) trouble = const Trouble(TroubleKind.offline);
      case HermesDisconnected() || HermesConnecting() || HermesClosed():
        return;
    }
    _chat.syncChanged();
  }

  /// Tries again what failed.
  void retry() {
    _failures = 0;
    _follow();
    _work();
  }

  /// Takes a frame of this session.
  void receive(HermesFrame frame) {
    if (_isClosed) return;
    switch (frame.event) {
      case SessionReplayGapEvent():
        _startOver();
      case SessionUnavailableEvent(:final reason):
        // The connection has let go of it already.
        _lease?.release();
        _lease = null;
        _failed(RpcError(-32000, reason, data: {'reason': reason}));
      case SessionSnapshotEvent(:final snapshot):
        if (_held == null) {
          _takeSnapshot(snapshot);
        } else {
          // Nothing was lost since an earlier one, and the events tell the rest.
          _from ??= snapshot;
          _work();
        }
      default:
        final held = _held;
        if (held == null) {
          _apply(frame);
        } else if (_from != null) {
          held.add(frame);
          if (held.length > _maxHeld) _askAgain();
        }
    }
  }

  void _takeSnapshot(HermesSnapshot snapshot) {
    if (!snapshot.isRunning && _chat.book.stopRunning()) needRows();
    _chat
      ..takeState(snapshot)
      ..takeOpenAsks(snapshot)
      ..syncChanged();
    _noteRevision(snapshot.revision);
  }

  void _apply(HermesFrame frame, {bool isNews = true}) {
    final event = frame.event;
    _chat.takeEvent(frame, isNews: isNews);
    if (!isNews) return;
    switch (event) {
      case SessionInfoEvent(:final info):
        _noteRevision(info.revision);
        // The end of the turn may have been missed.
        if (info.isRunning == false && _chat.book.isRunning) needRows();
      case SessionUpdatedEvent(:final mutation)
          when mutation.operation == 'delete':
        isGone = true;
        _chat.syncChanged();
      case SessionUpdatedEvent(:final mutation):
        _noteRevision(
          mutation.revision,
          hasRows: !_ofTheList.contains(mutation.operation),
        );
      case MessageCompleteEvent():
        needRows();
      default:
    }
  }

  /// Changes of what a list of chats shows.
  static const Set<String> _ofTheList = {'rename', 'archive', 'sidebar'};

  /// The machine changed the chat. When nothing runs, it can have stored rows
  /// that no event told of, unless it says that this [hasRows] none.
  void _noteRevision(int? revision, {bool hasRows = true}) {
    if (revision == null || revision == _revision) return;
    if (!hasRows && _revision == _readRevision) _readRevision = revision;
    _revision = revision;
    if (revision != _readRevision && !_chat.isRunning) needRows();
  }

  /// Events were lost. Those that come now have to wait for the next snapshot
  /// and for rows.
  void _startOver() {
    _held = [];
    _from = null;
  }

  void _askAgain() {
    _logger.info('Too many events wait for the messages of a chat');
    _lease?.release();
    _lease = null;
    _follow();
  }

  // Reading rows.

  /// The machine has stored something that events did not tell.
  void needRows() {
    if (_needsRows || _isClosed || isGone) return;
    _needsRows = true;
    _workIn(_pause);
  }

  void _workIn(Duration wait) {
    _next?.cancel();
    _next = Timer(wait, () {
      _follow();
      _work();
    });
  }

  void _work() {
    if (_isWorking || _isClosed) return;
    _isWorking = true;
    _next?.cancel();
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      while (!_isClosed && _isConnected) {
        if (_from != null) {
          await _reading.run(_catchUp);
        } else if (_needsRows && _held == null) {
          await _reading.run(_readEnd);
        } else {
          break;
        }
        _failures = 0;
      }
    } on CancelledException {
      // The chat or the connection was closed.
    } on Object catch (error) {
      _failed(error);
    } finally {
      _isWorking = false;
    }
  }

  void _failed(Object error) {
    if (_isClosed || error is CancelledException) return;
    // Everything begins again with the next connection.
    if (!_isConnected) return;
    final trouble = _line.troubleOf(error);
    _logger.info('Loading a chat failed: ${trouble.kind.name}');
    if (_held != null || _lease == null) {
      isGone = trouble.kind == TroubleKind.notFound;
      this.trouble = trouble;
      _chat.syncChanged();
    }
    if (!_isPassing(trouble.kind) || _failures >= _maxRetries) return;
    _workIn(_backoff.delayFor(++_failures));
  }

  static bool _isPassing(TroubleKind kind) => switch (kind) {
    TroubleKind.offline ||
    TroubleKind.unreachable ||
    TroubleKind.unknownHost ||
    TroubleKind.refused ||
    TroubleKind.timeout ||
    TroubleKind.notReady ||
    TroubleKind.busy ||
    TroubleKind.broken => true,
    _ => false,
  };

  /// Shows everything up to now, and applies events as they come from then on.
  Future<void> _catchUp() async {
    final from = _from;
    if (from == null) return;
    final book = _chat.book;
    final running = from.isRunning
        ? (generation: from.executionGeneration, startedAt: from.turnStartedAt)
        : null;
    final mark = book.mark;
    final page = await _transcript.readBack(
      (rows) => book.reaches(rows) && _hasStart(rows, from),
    );
    final repeated = await _repeat(from, page.rows, running);
    final held = _held;
    // The connection broke, and events were lost.
    if (_isClosed || held == null || !identical(from, _from)) return;
    _from = null;
    _held = null;
    _revision = _readRevision = from.revision;

    if (running == null || running.generation != book.liveGeneration) {
      book.stopRunning();
    }
    _chat.takeState(from);
    book.loseTrack(again: repeated?.frames.isNotEmpty ?? false);
    final position = from.lastSequence;
    var isPast = false;
    CatchUp(
      rows: page.rows,
      frames: [
        ...?repeated?.frames,
        for (final frame in held)
          if (repeated == null || _isAfter(repeated.last, frame)) frame,
      ],
      running: running,
      position: position,
    ).run(
      book,
      isStart: page.isStart,
      asOf: mark,
      apply: (frame) {
        final isNews = position == null || _isAfter(position, frame);
        if (isNews && !isPast) {
          isPast = true;
          _chat.takeOpenAsks(from);
        }
        _apply(frame, isNews: isNews);
      },
    );
    if (!isPast) _chat.takeOpenAsks(from);
    isCurrent = true;
    isGone = false;
    trouble = null;
    pages.noteEnd(page);
    _chat
      ..takeOpenRequests()
      ..endWasRead()
      ..syncChanged();
  }

  static bool _isAfter(int sequence, HermesFrame frame) =>
      (frame.sequence ?? sequence + 1) > sequence;

  /// Whether [rows] go back to the message that the machine works on.
  static bool _hasStart(List<HermesMessage> rows, HermesSnapshot state) {
    if (!state.isRunning) return true;
    final message = state.pending.working?.submissionId;
    final isThere =
        message != null &&
        rows.any((row) => row.submissionIds.contains(message));
    if (isThere) return true;
    // It may not be stored yet. A machine that was started again can go on with
    // an older one.
    if (message != null && rows.length < 2 * Transcript.pageSize) return false;
    return rows.any(
      (row) => switch (row.part) {
        RowRole.user || RowRole.hiddenPrompt || RowRole.wakeUp => true,
        _ => false,
      },
    );
  }

  /// The events of the turn that runs, back to something that [rows] have.
  Future<RepeatedEvents?> _repeat(
    HermesSnapshot from,
    List<HermesMessage> rows,
    RunningTurn? running,
  ) async {
    final position = from.lastSequence;
    if (position == null) {
      await _log.settle();
      final written = from.inflightText ?? '';
      if (running == null || written.isEmpty) return null;
      // An older server, which tells what was written so far.
      return (frames: [_writingOf(written)], last: -1);
    }
    if (running == null) return _log.after(position, epoch: from.replayEpoch);
    return _log.around(
      position,
      epoch: from.replayEpoch,
      isEnough: (frames) => CatchUp(
        rows: rows,
        frames: frames,
        running: running,
        position: position,
      ).isConnected,
    );
  }

  HermesFrame _writingOf(String text) => HermesFrame.decode({
    'type': 'message.delta',
    'session_id': sessionId,
    'payload': {'text': text},
  })!;

  /// Shows what the machine has stored at the end of the chat.
  Future<void> _readEnd() async {
    _needsRows = false;
    try {
      final book = _chat.book;
      final mark = book.mark;
      final revision = _revision;
      final steps = book.stretches.last?.steps.length ?? 0;
      final page = await _transcript.readBack(
        book.reaches,
        limit: (10 + 3 * steps).clamp(20, Transcript.pageSize),
      );
      await _log.settle();
      // Otherwise the connection broke, and they are read again.
      if (_isClosed || _held != null) return;
      // Everything that was sent has arrived, so its end will not come.
      if (!_chat.isRunning) book.stopRunning();
      _readRevision = revision;
      book.showEnd(page.rows, isStart: page.isStart, asOf: mark);
      pages.noteEnd(page);
      _chat
        ..endWasRead()
        ..syncChanged();
    } on Object {
      _needsRows = true;
      rethrow;
    }
  }

  /// Shows the end of the chat as the machine has it now.
  Future<void> readNow() => _reading.run(_readEnd);

  /// A turn has ended, and what it left is still to be read or being read.
  bool get hasUnread =>
      (_needsRows || _reading.isBusy) &&
      isCurrent &&
      !_chat.isRunning &&
      !_isClosed &&
      _isConnected;

  Future<void> readUnread() => _reading.run(() async {
    if (_needsRows && hasUnread) await _readEnd();
  });

  /// Loads the rows before those that are shown.
  Future<void> loadOlder() async {
    if (isLoadingOlder || pages.isAtStart || _isClosed) return;
    _line.requireConnected();
    isLoadingOlder = true;
    _chat.syncChanged();
    try {
      await _line.attempt(() => _reading.run(pages.showNext));
    } on CancelledException {
      // The chat was closed.
    } finally {
      isLoadingOlder = false;
      _chat.syncChanged();
    }
  }

  void close() {
    _isClosed = true;
    _next?.cancel();
    _lease?.release();
    _lease = null;
    _startOver();
  }
}
