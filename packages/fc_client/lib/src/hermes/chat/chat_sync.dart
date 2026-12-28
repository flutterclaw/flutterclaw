import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/trouble.dart';
import '../../timeline/catch_up.dart';
import '../line.dart';
import '../session_leases.dart';
import 'end_reader.dart';
import 'held_events.dart';
import 'older_pages.dart';
import 'synced_chat.dart';
import 'transcript.dart';

/// Brings a chat up to date with the machine and keeps it there.
///
/// Rows and events do not know what the others have told already. So rows are
/// only shown together with every event that was sent before they were read, and
/// what follows holds still until these are here.
final class ChatSync {
  ChatSync(
    this._chat,
    this._line, {
    required this.sessionId,
    required this._profile,
  }) {
    _end = EndReader(_line, sessionId: sessionId, profile: _profile);
    pages = OlderPages(_end.transcript, _chat.book);
  }

  static final Logger _logger = Logger('fc.client.hermes.chat');

  static const int _maxRetries = 6;

  /// The end of a turn is told in several events. Rows are read once for all of
  /// them.
  static const Duration _pause = Duration(milliseconds: 40);

  final SyncedChat _chat;
  final HermesLine _line;
  final String sessionId;
  final String _profile;
  final RetryBackoff _backoff = RetryBackoff();
  late final EndReader _end;
  late final OlderPages pages;

  /// One reader of rows at a time.
  final Mutex _reading = Mutex();

  SessionLease? _lease;

  /// Events that wait for the rows before them. Null while they are applied as
  /// they come.
  HeldEvents? _held = HeldEvents();

  /// The connection broke. What was missed comes before the next state.
  bool _isResuming = false;
  final Postponed _postponed = Postponed();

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

  /// The next state of the chat comes behind events that are not here yet.
  bool get _awaitsState =>
      _isResuming || _line.connection.isCatchingUp(sessionId);

  /// Everything is shown that the machine has told until now.
  bool get isFollowing => _held == null && !_awaitsState;

  /// Calls [action] as soon as everything is shown that it has told until now.
  void postpone(void Function() action) =>
      _postponed.add(action, after: _awaitsState ? null : _held?.lastSequence);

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
        return _chat.syncChanged();
      case HermesRetrying(:final failure) || HermesBlocked(:final failure):
        if (!isCurrent) trouble = _line.troubleOf(failure);
      case HermesWaitingForNetwork():
        if (!isCurrent) trouble = const Trouble(TroubleKind.offline);
      case HermesDisconnected() || HermesConnecting() || HermesClosed():
    }
    _isResuming = true;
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
        _chat.eventsLost();
        _startOver();
      case SessionUnavailableEvent(:final reason):
        // The connection has let go of it already, and the next one does not
        // ask what was missed.
        _chat.eventsLost();
        _lease?.release();
        _lease = null;
        _failed(RpcError(-32000, reason, data: {'reason': reason}));
      case SessionSnapshotEvent(:final snapshot):
        // An older server does not say whether something was missed.
        if (_isResuming && snapshot.lastSequence == null) {
          _chat.eventsLost();
          _startOver();
        }
        _isResuming = false;
        _postponed.stateCame(snapshot.lastSequence);
        final held = _held;
        if (held == null) {
          _postponed.release();
          _takeSnapshot(snapshot);
        } else {
          held.begin(snapshot);
          _work();
        }
      default:
        final held = _held;
        if (held == null) return _apply(frame);
        held.add(frame);
        if (held.isFull) _askAgain();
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
      case SessionUpdatedEvent(:final mutation)
          when _rewinds.contains(mutation.operation):
        _chat.book.wasRewound();
        _revision = mutation.revision;
        needRows();
      case SessionUpdatedEvent(:final mutation):
        _noteRevision(
          mutation.revision,
          hasRows: !_ofTheList.contains(mutation.operation),
        );
      case MessageCompleteEvent() || MessageUpdatedEvent():
        needRows();
      default:
    }
  }

  /// Changes that take messages off the end of a chat.
  static const Set<String> _rewinds = {'rewind', 'reset'};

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
  void _startOver() => _held = HeldEvents();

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
        if (_held?.from != null) {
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
    final held = _held;
    final from = held?.from;
    if (held == null || from == null) return;
    final book = _chat.book;
    final mark = book.mark;
    final (:page, :repeated, :running) = await _end.readTo(
      from,
      reach: (rows) => book.reaches(
        rows,
        pending: from.pending,
        isOver:
            !from.isRunning || from.executionGeneration != book.liveGeneration,
      ),
    );
    // The connection broke, and events were lost.
    if (_isClosed || !identical(held, _held)) return;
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
        for (final frame in held.frames)
          if (HeldEvents.isAfter(repeated?.last, frame)) frame,
      ],
      running: running,
      position: position,
    ).run(
      book,
      isStart: page.isStart,
      asOf: mark,
      apply: (frame) {
        _postponed.release(frame);
        final isNews = HeldEvents.isAfter(position, frame);
        if (isNews && !isPast) {
          isPast = true;
          _chat.takeOpenAsks(from);
        }
        _apply(frame, isNews: isNews);
      },
    );
    _postponed.release();
    if (!isPast) _chat.takeOpenAsks(from);
    isCurrent = true;
    isGone = false;
    trouble = null;
    pages.noteEnd(page);
    _chat
      ..takeOpenRequests()
      ..endWasRead()
      ..syncChanged();
    // Nobody can ask for what is older where there is nothing to see.
    if (book.stretches.isEmpty) {
      unawaited(loadOlder().onError<Trouble>((_, _) {}));
    }
  }

  /// Shows what the machine has stored at the end of the chat. False if events
  /// were lost meanwhile. Then [_catchUp] shows it.
  Future<bool> _readEnd() async {
    _needsRows = false;
    try {
      final book = _chat.book;
      late int mark;
      late int? revision;
      late RowPage page;
      do {
        mark = book.mark;
        revision = _revision;
        final steps = book.stretches.last?.steps.length ?? 0;
        page = await _end.readRows(
          book.reaches,
          limit: (10 + 3 * steps).clamp(20, Transcript.pageSize),
        );
        if (_isClosed || _held != null) return false;
      } while (book.wasRewoundAfter(mark));
      // Everything that was sent has arrived, so its end will not come.
      if (!_chat.isRunning) book.stopRunning();
      _readRevision = revision;
      book.showEnd(page.rows, isStart: page.isStart, asOf: mark);
      pages.noteEnd(page);
      _chat
        ..endWasRead()
        ..syncChanged();
      return true;
    } on Object {
      _needsRows = true;
      rethrow;
    }
  }

  /// Shows the end of the chat as the machine has it now. False if events were
  /// lost meanwhile, and it is only shown later.
  Future<bool> readNow() => _reading.run(_readEnd);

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
