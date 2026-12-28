import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'step_changes.dart';
import 'stretch.dart';
import 'stretch_list.dart';
import 'tool_facts.dart';

/// The long outputs of tools. Rows are asked for with the beginning of them
/// only, and with the rest when somebody wants to see it.
final class ToolOutputs {
  ToolOutputs(this._stretches, this._file);

  final StretchList _stretches;
  final FileMaker _file;

  /// The row that has more of the output of the step [id] than is shown. Null
  /// if there is none.
  int? rowOf(String id) {
    final place = _placeOf(id);
    if (place == null) return null;
    final (:stretch, :callId, :use) = place;
    if (!use.isOutputCut || (use.output?.length ?? 0) >= maxOutput - 1) {
      return null;
    }
    bool isResult(HermesMessage row) =>
        row.part == RowRole.toolResult &&
        row.toolCallId == callId &&
        row.isContentCut;
    // What became of a call can be told behind what others said since.
    return (stretch.rows.lastWhereOrNull(isResult) ??
            (isUniqueCall(callId)
                ? _stretches
                      .from(_stretches.indexOf(stretch) + 1)
                      .expand((later) => later.rows)
                      .firstWhereOrNull(isResult)
                : null))
        ?.rowId;
  }

  /// Shows what [row], which is whole, says about the step [id]. Returns whether
  /// anything changed.
  bool show(String id, HermesMessage row) {
    final place = _placeOf(id);
    if (place == null) return false;
    final (:stretch, :callId, :use) = place;
    final facts = readToolResult(
      use.tool,
      row.text,
      anchor: id,
      file: _file,
      failed: row.raw.boolean('is_error') ?? false,
    );
    final output = facts.output;
    if (output == null || output.length <= (use.output?.length ?? 0)) {
      return false;
    }
    final (step, index) = stretch.calls[callId]!;
    step.uses[index] = use.copyWith(
      // The end can be the only place that tells of a failure.
      state: facts.state == StepState.failed ? facts.state : use.state,
      output: output,
      isOutputCut: facts.isOutputCut,
    );
    _stretches.touch(stretch);
    return true;
  }

  ({Stretch stretch, String callId, ToolStep use})? _placeOf(String id) {
    for (final stretch in _stretches.newestFirst) {
      for (final MapEntry(key: callId, value: (step, index))
          in stretch.calls.entries) {
        if (step.uses[index] case final ToolStep use when use.id == id) {
          return (stretch: stretch, callId: callId, use: use);
        }
      }
    }
    return null;
  }
}
