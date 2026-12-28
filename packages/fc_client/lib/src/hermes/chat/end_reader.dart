import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../timeline/catch_up.dart';
import '../../timeline/row_facts.dart';
import '../line.dart';
import 'chat_facts.dart';
import 'event_log.dart';
import 'transcript.dart';

/// The end of a chat: its last rows, and the events that were repeated of what
/// runs, which can begin before the end of the rows.
typedef ChatEnd = ({
  RowPage page,
  RepeatedEvents? repeated,
  RunningTurn? running,
});

/// Reads what a machine has of the end of a chat.
///
/// Rows come over REST and events over the socket. So after rows have come,
/// something is asked for on the socket: with that answer everything is here
/// that was sent before they were read.
final class EndReader {
  EndReader(
    HermesLine line, {
    required this._sessionId,
    required String profile,
  }) : transcript = Transcript(line, sessionId: _sessionId, profile: profile),
       _log = EventLog(line, sessionId: _sessionId, profile: profile);

  final String _sessionId;
  final Transcript transcript;
  final EventLog _log;

  /// The last [limit] rows, or more until they [reach] what is known.
  Future<RowPage> readRows(
    bool Function(List<HermesMessage> rows) reach, {
    required int limit,
  }) async {
    final page = await transcript.readBack(reach, limit: limit);
    await _log.settle();
    return page;
  }

  /// Everything up to the state [from], back to the message that the machine
  /// works on, and until the rows [reach] what is known.
  Future<ChatEnd> readTo(
    HermesSnapshot from, {
    required bool Function(List<HermesMessage> rows) reach,
  }) async {
    final running = from.isRunning
        ? (
            generation: from.executionGeneration,
            turnId: from.raw.text('turn_id'),
            startedAt: from.turnStartedAt,
          )
        : null;
    final page = await transcript.readBack(
      (rows) => reach(rows) && _hasStart(rows, from),
    );
    return (
      page: page,
      repeated: await _repeat(from, page.rows, running),
      running: running,
    );
  }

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
    'session_id': _sessionId,
    'payload': {'text': text},
  })!;
}
