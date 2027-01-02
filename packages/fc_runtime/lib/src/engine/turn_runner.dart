import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/model_trouble.dart';
import '../kernel/refuse.dart';
import 'compactor.dart';
import 'model_step.dart';
import 'stand_in.dart';
import 'step.dart';
import 'tool_round.dart';
import 'turn.dart';
import 'turn_end.dart';
import 'turn_files.dart';

final Logger _log = Logger('fc.engine.turn');

/// The state machine every turn goes through, whoever asked: read notes, make
/// room, call the model, store its answer, run the tools, and again.
final class TurnRunner {
  TurnRunner(this._turn, this._compactor)
    : _model = ModelStep(_turn, _compactor),
      _tools = ToolRound(_turn),
      _end = TurnEnd(_turn);

  final Turn _turn;
  final Compactor _compactor;
  final ModelStep _model;
  final ToolRound _tools;
  final TurnEnd _end;

  /// Runs the turn to its end, which is announced exactly once. [openCalls] are
  /// calls an earlier process stored but did not run. Never throws.
  Future<void> run({List<ToolCallPart> openCalls = const []}) async {
    try {
      final step = await _loop(openCalls);
      _end.completed(step);
    } on CancelledException {
      _end.interrupted();
    } on TurnFailure catch (failure) {
      _end.failed(failure.error);
    } on Object catch (error, stack) {
      if (_turn.cancel.isCancelled) return _end.interrupted();
      if (isOutOfSpace(error)) {
        _log.warning('A turn ended because the phone is full');
        return _end.failed(
          const LlmException(
            LlmFailure.unknown,
            noSpaceLeft,
            code: noSpaceCode,
          ),
        );
      }
      _log.severe('A turn failed because of a bug', error, stack);
      _end.failed(
        LlmException(
          LlmFailure.unknown,
          'Something went wrong in the app (${error.runtimeType}).',
        ),
      );
    }
  }

  Future<StepFinal> _loop(List<ToolCallPart> openCalls) async {
    final turn = _turn;
    // What a file becomes depends on the model that reads it.
    if (chooseStandIn(turn) case final looking?) await looking;
    await readFiles(turn);
    if (openCalls.isNotEmpty) await _tools.run(openCalls);
    while (true) {
      turn.cancel.throwIfCancelled();
      await turn.lease.take(turn.cancel);
      turn.readNotes();
      // The model of a call is not sent the history again and again.
      if (!(turn.exchange?.isLive ?? false)) await _compactor.beforeCall(turn);
      turn.readNotes(); // Making room can take a while.
      switch (await _model.run()) {
        case StepAgain():
          break;
        case StepTools(:final calls):
          await _tools.run(calls);
        case final StepFinal step:
          return step;
      }
    }
  }
}
