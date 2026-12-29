import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'helper_writer.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'step_changes.dart';
import 'stretch.dart';
import 'text_writer.dart';
import 'tool_facts.dart';

/// Writes what the agent does into a [Stretch], from rows or from events. Both
/// ways lead to the same steps with the same ids.
final class StepWriter extends TextWriter {
  const StepWriter(super.stretch, super.file);

  static const int _keptWhileRunning = 4 * 1024;

  /// A row of the agent is one step. [useIds] are the ids that uses of tools
  /// had before the row was known, by the ids of their calls. [taken] are all
  /// ids that the turn has already, with the calls they belong to.
  void agentRow(
    HermesMessage row, {
    Map<String, String> useIds = const {},
    Map<String, String?> taken = const {},
  }) {
    final at = step(isNew: true);
    if (row.rowId case final rowId?) stretch.rowSteps[rowId] = at.id;
    final reasoning = row.storedReasoning?.trim();
    if (reasoning != null && reasoning.isNotEmpty) {
      at.thought = Thought(id: at.thoughtId, text: reasoning);
    }
    final content = agentText(row.storedText, anchor: at.textId, file: file);
    final wasStopped = row.wasInterrupted;
    if (content.text.isNotEmpty ||
        content.files.isNotEmpty ||
        (wasStopped && row.toolCalls.isEmpty)) {
      at.text = StepText(
        text: content.text,
        files: content.files,
        at: row.timestamp,
        rowId: row.rowId,
        model: row.metadata.text('model'),
        standsInFor: row.metadata.text('stands_in_for'),
        effort: row.metadata.text('effort'),
        footer: row.metadata.text('runtime_footer'),
        delivery: row.undelivered,
        pictures: row.metadata.strings('pictures'),
        end: wasStopped
            ? ReplyEnd.stopped
            : row.finishReason == 'length'
            ? ReplyEnd.cut
            : ReplyEnd.complete,
      );
    }
    for (final call in row.toolCalls) {
      final (:name, :arguments) = unwrapCall(call.name, call.arguments);
      final next = stretch.names.nextUse;
      final isFree = !taken.containsKey(next) || taken[next] == call.id;
      final id =
          useIds[call.id] ?? (isFree ? null : stretch.names.useOf(call.id));
      if (id != null) stretch.names.nameNextUse(id);
      _use(call.id, name, arguments: arguments, startedAt: row.timestamp);
    }
  }

  /// The result of a tool. When its call is not here, the use had the id
  /// [knownId] before.
  void toolRow(HermesMessage row, {String? knownId}) {
    final callId = row.toolCallId ?? 'row:${row.rowId}';
    if (!stretch.calls.containsKey(callId)) {
      final (:name, :arguments) = unwrapCall(
        row.toolName ?? 'tool',
        row.toolArguments ?? const {},
      );
      final said = row.toolContext;
      if (isUniqueCall(callId)) {
        _useElsewhere(
          callId,
          name,
          arguments: arguments,
          said: said,
          knownId: knownId,
        );
      } else {
        if (knownId != null) stretch.resume(knownId);
        step();
        _use(callId, name, arguments: arguments, said: said);
      }
    }
    final use = _useOf(callId)!;
    if (row.rowId case final rowId?) stretch.rowSteps[rowId] = use.id;
    final name = row.toolName ?? use.tool;
    final tool = name == 'tool_call' ? use.tool : name;
    _finish(
      callId,
      readToolResult(
        tool,
        row.text,
        anchor: use.id,
        file: file,
        failed: row.raw.boolean('is_error') ?? false,
        isCut: row.isContentCut,
      ),
      tool: tool,
      label: _join([
        for (final label in row.raw.objects('labels')) ?label.text('text'),
      ]),
    );
  }

  /// The turn that the rows end with still runs, and so do the tools whose
  /// results are not there.
  void reopen() {
    final last = stretch.steps.lastOrNull;
    if (last == null) return;
    for (final (index, use) in last.uses.indexed) {
      if (use is ToolStep && use.hasNoResult) {
        last.uses[index] = use.copyWith(state: StepState.running);
      }
    }
  }

  /// All tools of [step] have ended. What became of those that still seem to run
  /// is only in the rows. Returns whether there were any.
  bool endTools(Step? step) {
    if (step == null) return false;
    var hasChanged = false;
    for (final (index, use) in step.uses.indexed) {
      if (use is! ToolStep || use.state != StepState.running) continue;
      step.uses[index] = use.copyWith(state: StepState.done, isOver: true);
      hasChanged = true;
    }
    return hasChanged;
  }

  /// Nothing more comes. What still seems to run was cut off.
  void end() {
    stretch
      ..drafts.clear()
      ..isAtBoundary = false;
    for (final step in stretch.steps) {
      endThought(step);
      step.uses.removeWhere(TextWriter.isDraft);
      for (final (index, use) in step.uses.indexed) {
        if (use is ToolStep && use.state == StepState.running) {
          step.uses[index] = use.copyWith(
            state: StepState.skipped,
            isOver: true,
          );
        } else if (use is Helper && use.state == StepState.running) {
          step.uses[index] = use.stopped(StepState.skipped);
        }
      }
    }
  }

  /// The model begins to write a call. Only one is shown at a time, because the
  /// id of the next one follows from this one.
  bool toolDrafted(String name) {
    final last = stretch.steps.lastOrNull;
    final isNew = last != null && last.hasStartedUses;
    final at = step(isNew: isNew);
    endThought(at);
    sealText();
    stretch.drafts.add(name);
    return _showDraft(at);
  }

  bool _showDraft(Step at) {
    final name = stretch.drafts.firstOrNull;
    if (name == null || at.uses.any(TextWriter.isDraft)) return false;
    at.uses.add(
      ToolStep(
        id: stretch.names.nextUse,
        tool: name,
        state: StepState.preparing,
        isParallel: at.uses.isNotEmpty,
      ),
    );
    return true;
  }

  /// A tool was called: now, or before the first row that is here when it
  /// [isOld].
  bool toolStarted(ToolStartEvent event, {DateTime? at, bool isOld = false}) {
    // The rows can have had it before. A number can stand for another call.
    final known = _knownUse(
      event.callId,
      event.name,
      event.arguments,
      isOld: isOld,
    );
    if (known != null &&
        (isOld ||
            known.state == StepState.running ||
            isUniqueCall(event.callId))) {
      return false;
    }
    _called(
      event.callId,
      event.name,
      event.arguments,
      said: event.context,
      label: _labelOf(event.labels),
      at: at,
      isOld: isOld,
    );
    return true;
  }

  void _called(
    String callId,
    String calledName,
    JsonMap calledWith, {
    required String? said,
    required DateTime? at,
    required bool isOld,
    String? label,
  }) {
    final (:name, :arguments) = unwrapCall(calledName, calledWith);
    if (isOld && isUniqueCall(callId)) {
      _useElsewhere(callId, name, arguments: arguments, said: said);
      return;
    }
    final target = step();
    endThought(target);
    sealText();
    if (!stretch.drafts.remove(calledName)) stretch.drafts.remove(name);
    target.uses.removeWhere(TextWriter.isDraft);
    _use(
      callId,
      name,
      arguments: arguments,
      said: said,
      label: label,
      startedAt: at,
    );
    _showDraft(target);
  }

  bool toolProgressed(ToolProgressEvent event) {
    final total = event.total;
    final progress = switch (event.percent) {
      final percent? => percent / 100,
      null => total != null && total > 0 ? event.progress / total : null,
    };
    return _change(
      event.callId,
      (use) => use.copyWith(
        progress: progress?.clamp(0, 1).toDouble(),
        message: event.message,
      ),
    );
  }

  /// A running tool wrote [chunk]. Only the end is kept until its result says
  /// everything.
  bool toolWrote(String callId, String chunk) => _change(callId, (use) {
    final whole = withoutColors((use.output ?? '') + chunk);
    final isLong = whole.length > _keptWhileRunning;
    return use.copyWith(
      output: isLong
          ? whole.substring(whole.length - _keptWhileRunning)
          : whole,
      isOutputCut: isLong || use.isOutputCut,
    );
  });

  /// Returns what the result says, or null when that was known.
  ToolResultFacts? toolDone(
    ToolCompleteEvent event, {
    DateTime? at,
    bool isOld = false,
  }) {
    final ToolCompleteEvent(:callId, :name, :arguments) = event;
    if (_knownUse(callId, name, arguments, isOld: isOld) == null) {
      _called(
        event.callId,
        event.name,
        event.arguments,
        said: event.context,
        at: at,
        isOld: isOld,
      );
    }
    final use = _useOf(event.callId)!;
    if (use.isEndKnown) return null;
    final tool = event.name == 'tool_call' ? use.tool : event.name;
    var facts = readToolResult(
      tool,
      event.resultText ??
          switch (event.result) {
            null => '',
            final String text => text,
            final json => jsonEncode(json),
          },
      anchor: use.id,
      file: file,
      failed: event.isError,
    );
    if (event.imagePath case final path?) {
      facts = facts.withFile(file(path, anchor: use.id));
    }
    _finish(
      event.callId,
      facts,
      tool: tool,
      label: _labelOf(event.labels),
      summary: event.summary,
      duration: event.duration,
      diff: event.inlineDiff == null ? null : withoutColors(event.inlineDiff!),
    );
    return facts;
  }

  bool helperChanged(SubagentEvent event) =>
      HelperWriter(stretch).changed(event);

  static String? _labelOf(List<ToolLabel> labels) =>
      _join([for (final label in labels) label.text]);

  static String? _join(List<String> texts) {
    final said = texts.where((text) => text.trim().isNotEmpty).join(', ');
    return said.isEmpty ? null : said;
  }

  ToolStep? _useOf(String callId) => switch (stretch.calls[callId]) {
    null => null,
    (final step, final index) => step.uses[index] as ToolStep,
  };

  /// The use of [callId], unless the model started again with its numbers and
  /// the events between that one and this call were missed. An [isOld] one is
  /// always the last that had its number.
  ToolStep? _knownUse(
    String callId,
    String calledName,
    JsonMap calledWith, {
    required bool isOld,
  }) {
    final use = _useOf(callId);
    if (use == null || isOld || calledWith.isEmpty || isUniqueCall(callId)) {
      return use;
    }
    final (:name, :arguments) = unwrapCall(calledName, calledWith);
    final target = targetOf(arguments);
    final isOther =
        use.tool != name ||
        use.target != null && target != null && use.target != target;
    return isOther ? null : use;
  }

  /// The tool was called in another stretch, or before the first row.
  void _useElsewhere(
    String callId,
    String name, {
    required JsonMap arguments,
    String? said,
    String? knownId,
  }) => stretch.addStray(
    callId,
    ToolStep(
      id: knownId ?? stretch.names.resultOf(callId),
      tool: name,
      arguments: arguments,
      target: targetOf(arguments, said: said),
      state: StepState.running,
    ),
  );

  void _use(
    String callId,
    String name, {
    required JsonMap arguments,
    String? said,
    String? label,
    DateTime? startedAt,
  }) {
    final at = step();
    stretch.addUse(
      callId,
      at,
      ToolStep(
        id: stretch.names.nextUse,
        tool: name,
        arguments: arguments,
        target: targetOf(arguments, said: said),
        label: label,
        state: StepState.running,
        startedAt: startedAt,
        isParallel: at.uses.any((use) => use is ToolStep),
      ),
    );
  }

  /// Changes the use of [callId]. Returns false when there is none, or when it
  /// has ended.
  bool _change(String callId, ToolStep Function(ToolStep use) change) {
    final place = stretch.calls[callId];
    if (place == null) return false;
    final (at, index) = place;
    final use = at.uses[index] as ToolStep;
    if (use.state != StepState.running) return false;
    at.uses[index] = change(use);
    return true;
  }

  void _finish(
    String callId,
    ToolResultFacts facts, {
    required String tool,
    String? label,
    String? summary,
    Duration? duration,
    String? diff,
  }) {
    final (at, index) = stretch.calls[callId]!;
    final use = at.uses[index] as ToolStep;
    at.uses[index] = ToolStep(
      id: use.id,
      tool: tool,
      arguments: use.arguments,
      target: use.target,
      label: label ?? use.label,
      state: facts.state,
      startedAt: use.startedAt,
      duration: duration,
      summary: summary,
      output: facts.output,
      isOutputCut: facts.isOutputCut,
      diff: facts.diff ?? diff,
      files: facts.files,
      place: use.place,
      isParallel: use.isParallel,
    );
    if (facts.todos case final todos?) stretch.latestTodos = todos;
    if (facts.helpers.isNotEmpty) {
      HelperWriter(stretch).readResults(at, index, facts.helpers);
    }
  }
}

final RegExp _colors = RegExp('\u001b\\[[0-9;]*m');

/// [text] without the marks that color it in a terminal.
String withoutColors(String text) =>
    text.contains('\u001b') ? text.replaceAll(_colors, '') : text;
