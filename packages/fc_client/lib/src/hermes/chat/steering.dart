import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/trouble.dart';
import '../line.dart';
import 'handovers.dart';

/// What became of a note, with the number of the turn that got it, and with the
/// name under which the machine stores it, if it says so.
typedef NoteReceipt = ({
  NoteOutcome outcome,
  int? generation,
  String? storedAs,
});

/// What became of a note to the turn that runs.
enum NoteOutcome {
  delivered,

  /// It waits in the line of the machine, and gets a turn of its own.
  queued,

  /// The turn was over, and the machine has nothing.
  refused,
}

/// Gives messages to the turn that runs instead of waiting for its end.
final class Steering {
  Steering(this._line, this._handovers);

  static final Logger _log = Logger('fc.client.hermes.sender');

  /// Nobody can find out, so the user has to.
  static const Trouble uncertain = Trouble(
    TroubleKind.broken,
    detail: 'The machine does not say whether the agent got this message',
  );

  static const NoteReceipt _refused = (
    outcome: NoteOutcome.refused,
    generation: null,
    storedAs: null,
  );

  final HermesLine _line;
  final Handovers _handovers;

  /// Whether the machine gives a prompt in its line to the turn that runs, and
  /// the greeting of the connection on which that was found out.
  bool _givesQueued = false;
  HermesReady? _asked;

  HermesPrompts get _prompts => _line.gateway.prompts;

  /// Hands over the message [id], which says [text]. [working] is the admission
  /// of the turn that runs, if that began with a message, and [lastRow] the last
  /// row that is stored. With [cancel] somebody else sends it from then on, over
  /// a new connection.
  Future<NoteReceipt> steer(
    String sessionId, {
    required String id,
    required String text,
    required String? working,
    required Future<int?> Function() lastRow,
    CancelToken? cancel,
  }) async {
    if (working != null && await _canGiveQueued(sessionId, working)) {
      return _throughLine(sessionId, id, text);
    }
    if (_handovers.wasPrompt(id)) return _refused;
    final before = await lastRow();
    cancel?.throwIfCancelled();
    // The machine does not know a note again that comes twice.
    _handovers.begin(id, lastRow: before);
    final HermesCorrection note;
    try {
      note = await _prompts.steer(sessionId, text);
    } on RpcError {
      _handovers.end(id);
      rethrow;
    }
    if (note.mayHaveArrived) {
      _handovers.ask(id);
      throw uncertain;
    }
    _handovers.end(id);
    return (
      outcome: note.delivered ? NoteOutcome.delivered : NoteOutcome.refused,
      generation: note.executionGeneration,
      storedAs: note.submissionId,
    );
  }

  /// First into the line, which can be repeated, and from there to the turn.
  Future<NoteReceipt> _throughLine(
    String sessionId,
    String id,
    String text,
  ) async {
    _handovers.sendPrompt(id);
    final sent = await _prompts.submit(
      sessionId,
      text,
      submissionId: id,
      queued: true,
    );
    final admission = sent.admission;
    const isQueued = (
      outcome: NoteOutcome.queued,
      generation: null,
      storedAs: null,
    );
    if (admission?.status != AdmissionStatus.queued) return isQueued;
    try {
      final given = await _prompts.steerQueued(sessionId, admission!.id);
      return (
        outcome: NoteOutcome.delivered,
        generation: given.executionGeneration,
        storedAs: null,
      );
    } on RpcError catch (error) {
      // The turn is over. The message is the next one in the line.
      _log.info('A note waits for a turn of its own: ${error.reason}');
      return isQueued;
    }
  }

  /// No machine says whether it can. So it is asked to give the prompt
  /// [working] to itself, which all of them refuse, but for different reasons.
  Future<bool> _canGiveQueued(String sessionId, String working) async {
    final connection = _line.connection;
    if (!connection.isCanonical) return false;
    final ready = connection.ready;
    if (identical(_asked, ready)) return _givesQueued;
    try {
      await _prompts.steerQueued(sessionId, working);
      return false;
    } on RpcError catch (error) {
      final can = error.reason == 'admission_started';
      final cannot =
          error.reason == 'unsupported_control' ||
          error.code == RpcError.methodNotFoundCode;
      if (can || cannot) {
        _asked = ready;
        _givesQueued = can;
      }
      return can;
    }
  }
}
