import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/agent.dart';
import '../../api/host.dart';
import '../../api/refusal.dart';
import '../../api/tool.dart';
import '../../attachments/attachment_shelf.dart';
import '../../kernel/kernel.dart';
import '../../kernel/ports.dart';
import '../../mcp/mcp_tool.dart';
import '../discovery/batch_tool.dart';
import '../host_tool.dart';
import '../net/safe_http.dart';
import '../policy/call_decision.dart';
import '../policy/missing_permissions.dart';
import '../policy/session_state.dart';
import '../policy/tool_policy.dart';
import '../terminal/instructions_guard.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'approver.dart';
import 'arguments.dart';
import 'result_shaper.dart';

final Logger _log = Logger('fc.tools');

/// Runs one call through every step, from the policy to the final text.
final class ToolExecutor {
  ToolExecutor(this._kernel, this._states, this._policy, this._shaper)
    : _approver = Approver(_kernel),
      _shelf = AttachmentShelf(_kernel);

  final Kernel _kernel;
  final ToolSessionStates _states;
  final ToolPolicy _policy;
  final ResultShaper _shaper;
  final Approver _approver;
  final AttachmentShelf _shelf;

  Future<ToolResult> execute(
    ToolMatch match,
    ToolContext context, {
    void Function()? onStart,
  }) async {
    try {
      context.cancel.throwIfCancelled();
      final tool = match.tool;
      return tool is BatchTool
          ? await _runBatch(tool, context, onStart)
          : await _run(match, context, onStart);
    } on CancelledException {
      if (context.cancel.isCancelled) rethrow;
      return const ToolResult.error('The tool stopped by itself.');
    } on Object catch (error, stack) {
      _log.severe('${match.tool.name} could not be run', error, stack);
      return ToolResult.error(
        '${match.tool.name} failed because of an internal error.',
      );
    }
  }

  Future<ToolResult> _run(
    ToolMatch match,
    ToolContext context,
    void Function()? onStart,
  ) async {
    final ToolMatch(:tool, :arguments) = match;
    final descriptor = tool.descriptor;
    final agent = _kernel.agents.find(context.agentId);
    if (agent == null) return _refused('This agent no longer exists.');
    if (!tool.isAvailable(context.principal)) {
      final reason = tool is ExplainsAbsence
          ? (tool as ExplainsAbsence).absenceReason
          : null;
      return _refused(
        '${tool.name} is not available right now.'
        '${reason == null ? '' : ' $reason'}',
      );
    }
    if (tool case final WorksInPart partly) {
      if (partly.missingFor(arguments) case final missing?) {
        return _refused('${tool.name} cannot do this right now. $missing');
      }
    }
    final needsApp = tool.needsForegroundFor(arguments);
    final mayWait =
        needsApp &&
        descriptor.waitsForUser &&
        _kernel.interactions.canAsk(context.principal);
    if (needsApp && !mayWait && !_isInApp) {
      return _refused(
        '${tool.name} only works while the app is open on the screen of the '
        'phone. Ask the user to open it.',
      );
    }

    var decision = _policy.decide(tool, arguments, context, agent: agent);
    if (decision case final CallRefused refusal) {
      return _refusedBy(refusal, context);
    }
    final guard = _states.of(context.sessionId).guard;
    final repetition = guard.refusal(
      tool.name,
      arguments,
      turnId: context.turnId,
      isUnattended: !_kernel.interactions.canAsk(context.principal),
    );
    if (repetition != null) return _refused(repetition);

    if (decision is CallNeedsLookUp) {
      final described = await (tool as LooksUpCalls).lookUp(arguments, context);
      context.cancel.throwIfCancelled();
      if (described.obstacle case final obstacle?) return _refused(obstacle);
      decision = _policy.decide(
        tool,
        arguments,
        context,
        // The user may have changed something in the meantime.
        agent: _kernel.agents.find(context.agentId) ?? agent,
        described: described,
      );
      if (decision case final CallRefused refusal) {
        return _refusedBy(refusal, context);
      }
    }

    final risk = switch (decision) {
      CallAllowed(:final risk) || CallNeedsApproval(:final risk) => risk,
      CallRefused() || CallNeedsLookUp() => descriptor.risk,
    };
    if (decision is CallNeedsApproval) {
      final refusal = await _approver.settle(
        decision,
        tool,
        context,
        _policy,
        goesOnInApp: mayWait,
      );
      if (refusal != null) return refusal;
      context.cancel.throwIfCancelled();
    } else if (mayWait && !_isInApp) {
      final refusal = await _approver.invite(tool, arguments, context, risk);
      if (refusal != null) return refusal;
      context.cancel.throwIfCancelled();
    }

    await _shelf.restoreNamed(
      arguments,
      agentId: context.agentId,
      workspace: context.workspace,
      cancel: context.cancel,
    );
    context.cancel.throwIfCancelled();
    onStart?.call();
    final letGo = tool is HostToolAdapter && descriptor.toolset == screenToolset
        ? await _kernel.gate.takeScreen(context.cancel)
        : null;
    final ToolResult result;
    try {
      result = await _runGuarded(
        tool,
        arguments,
        context,
        keepsInstructions: switch (decision) {
          CallAllowed(:final keepsInstructions) ||
          CallNeedsApproval(:final keepsInstructions) => keepsInstructions,
          CallRefused() || CallNeedsLookUp() => false,
        },
        keepsToSite: switch (decision) {
          CallAllowed(:final keepsToSite) ||
          CallNeedsApproval(:final keepsToSite) => keepsToSite,
          CallRefused() || CallNeedsLookUp() => false,
        },
        agent: agent,
      );
    } finally {
      letGo?.call();
    }
    context.cancel.throwIfCancelled();

    final isUntrusted =
        result.quotesOthers ||
        result.wasExecuted &&
            !result.isUnknown &&
            (tool.hasUntrustedOutputFor(arguments) ||
                (tool is HasVariableTrust &&
                    (tool as HasVariableTrust).returnsUntrustedText(
                      arguments,
                      result,
                    )));
    if (isUntrusted && (result.text.isNotEmpty || result.media.isNotEmpty) ||
        result.quote.isNotEmpty) {
      _states.of(context.sessionId).markUntrusted(context.turnId);
    }
    final (:note, :isRepetition) = guard.record(
      tool.name,
      arguments,
      result,
      risk: risk,
      turnId: context.turnId,
    );
    // Nobody but a model reads it, and a server judges its arguments itself.
    final ignored = context.turnId == null || tool is McpTool
        ? null
        : unknownArguments(tool.name, arguments, descriptor.parameters);
    return _shaper.shape(
      result,
      tool: tool,
      context: context,
      isUntrusted: isUntrusted,
      pagesItself: tool is PagesItsResults,
      note: note == null && ignored == null
          ? null
          : [?ignored, ?note].join(' '),
      isRepetition: isRepetition,
    );
  }

  bool get _isInApp => _kernel.host.status.isForeground;

  Future<ToolResult> _runGuarded(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required bool keepsInstructions,
    required bool keepsToSite,
    required AgentProfile agent,
  }) async {
    Future<ToolResult> run() =>
        _runTool(tool, arguments, context, keepsToSite: keepsToSite);
    if (!keepsInstructions) return run();
    final guard = InstructionsGuard(agent);
    String? note;
    final ToolResult result;
    try {
      result = await run();
    } finally {
      // Also when the user stopped the command half-way.
      note = guard.restore();
    }
    return note == null
        ? result
        : ToolResult(
            text: '${result.text}\n$note',
            isError: result.isError,
            media: result.media,
            isForUser: result.isForUser,
            summary: result.summary,
            data: result.data,
            wasExecuted: result.wasExecuted,
            isUnknown: result.isUnknown,
            quotesOthers: result.quotesOthers,
            quote: result.quote,
          );
  }

  /// The tool itself, with its time limit. Whatever it throws becomes a result.
  Future<ToolResult> _runTool(
    Tool tool,
    JsonMap arguments,
    ToolContext context, {
    required bool keepsToSite,
  }) async {
    final token = context.cancel.child();
    var isLate = false;
    final timer = Timer(tool.descriptor.timeout, () {
      isLate = true;
      token.cancel('timeout');
    });
    try {
      return await token.race(
        tool.run(
          arguments,
          ToolContext(
            agentId: context.agentId,
            sessionId: context.sessionId,
            callId: context.callId,
            turnId: context.turnId,
            principal: context.principal,
            workspace: context.workspace,
            cancel: token,
            onProgress: context.onProgress,
            keepsToSite: keepsToSite,
            say: context.say,
          ),
        ),
      );
    } on CancelledException {
      if (!isLate) rethrow;
      final limit = tool.descriptor.timeout;
      final text = limit.inSeconds < 1
          ? '${limit.inMilliseconds} ms'
          : '${limit.inSeconds} seconds';
      return ToolResult.error(
        '${tool.name} did not finish within $text and was stopped. It may have '
        'done part of its work.',
        isUnknown: tool.riskOf(arguments).hasEffects,
      );
    } on ToolFailure catch (failure) {
      return ToolResult.error(
        failure.message,
        wasExecuted: failure.wasExecuted,
        isUnknown: failure.isUnknown,
        quotesOthers: failure.quotesOthers,
        data: {'problem': ?failure.problem},
      );
    } on SafeHttpException catch (error) {
      return ToolResult.error(error.message, wasExecuted: error.wasSent);
    } on RuntimeRefusal catch (refusal) {
      return ToolResult.error(
        refusal.detail ?? 'Refused: ${refusal.reason.token}.',
        wasExecuted: false,
      );
    } on JsonShapeError catch (error) {
      return ToolResult.error('$error', wasExecuted: false);
    } on Exception catch (error, stack) {
      _log.warning('${tool.name} failed', error, stack);
      return ToolResult.error(
        '${tool.name} failed: ${redactSecrets('$error')}',
      );
    } finally {
      timer.cancel();
      token.dispose();
    }
  }

  /// Several calls the model sent as one. Each is judged and run by itself, in
  /// order, and a failure does not stop the others.
  Future<ToolResult> _runBatch(
    BatchTool batch,
    ToolContext context,
    void Function()? onStart,
  ) async {
    var isStarted = false;
    void start() {
      if (isStarted) return;
      onStart?.call();
      // Only now: when it fails, the next call has to report the start.
      isStarted = true;
    }

    final results = <ToolResult>[];
    for (final (index, match) in batch.matches.indexed) {
      results.add(
        await execute(
          match,
          ToolContext(
            agentId: context.agentId,
            sessionId: context.sessionId,
            callId: '${context.callId ?? 'call'}-${index + 1}',
            turnId: context.turnId,
            principal: context.principal,
            workspace: context.workspace,
            cancel: context.cancel,
            onProgress: context.onProgress,
            say: context.say,
          ),
          onStart: start,
        ),
      );
    }
    return batch.combine(results, context.say);
  }

  ToolResult _refusedBy(CallRefused refusal, ToolContext context) {
    if (refusal.missing case final tool?) {
      MissingPermissions(_kernel).refused(context, tool);
    }
    return _refused('${refusal.reason} Do not try it again.');
  }

  static ToolResult _refused(String text) =>
      ToolResult.error(text, wasExecuted: false);
}
