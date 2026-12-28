import 'dart:collection';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/admission_rows.dart';
import '../encode/mutation_rows.dart';
import '../encode/turn_result.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/question_desk.dart';
import '../wire/refusals.dart';
import 'prompt_input.dart';
import 'turn_controls.dart';

/// Sending prompts and following what becomes of them.
final class PromptMethods {
  PromptMethods(this._questions);

  static const int _maxWithdrawn = 256;

  /// Read when it is needed, because the desk belongs to the connections.
  final QuestionDesk Function() _questions;

  /// Prompts that were cancelled before they arrived: the cancel overtook them
  /// on a new connection. They are answered as cancelled and never run.
  final LinkedHashSet<(String, String, String)> _withdrawn = LinkedHashSet();

  void addTo(MethodTable table) {
    const waiting = {'session_id': Param.text, 'admission_id': Param.text};
    table
      ..add(
        'prompt.submit',
        required: {'session_id': Param.text, 'text': Param.text},
        optional: promptOptions,
        handler: _submit,
      )
      ..add(
        'prompt.receipt',
        required: waiting,
        optional: {'include_result': Param.flag},
        handler: _receipt,
      )
      ..add(
        'prompt.cancel',
        required: {'session_id': Param.text},
        optional: {
          'admission_id': Param.text,
          'input_id': Param.text,
          'admission_ids': Param.list,
          'input_ids': Param.list,
        },
        isOrdered: false,
        handler: _cancel,
      )
      ..add(
        'prompt.resolve_unknown',
        required: {...waiting, 'execution_generation': Param.whole},
        handler: _resolveUnknown,
      )
      ..add(
        'prompt.resume_queue',
        required: {'session_id': Param.text},
        handler: (call) async {
          final session = call.session();
          await call.runtime.prompts.resumeQueue(session.id);
          return sessionHandle(call.runtime, call.session());
        },
      )
      // Not in a line behind a slow request about the chat: it stops the turn.
      ..add(
        'prompt.send_queued_next',
        required: waiting,
        isOrdered: false,
        handler: _sendNext,
      )
      // The runtime neither edits a waiting prompt nor hands it to the turn
      // that runs. `controls` of the prompt says so; this is for the others.
      ..add('prompt.steer_queued', required: waiting, handler: _refuseQueued)
      ..add(
        'prompt.replace_queued',
        required: {...waiting, 'submission_id': Param.text, 'text': Param.text},
        optional: {
          'surface': Param.text,
          'attachments': Param.list,
          'display_kind': Param.text,
          'title_preview': Param.text,
          'reply_to': Param.object,
        },
        handler: _refuseQueued,
      );
  }

  Future<JsonMap> _submit(HermesCall call) async {
    final session = call.attachedSession();
    final submissionId = [
      call.optText('submission_id'),
      call.optText('input_id'),
    ].nonNulls.firstWhere((id) => id.isNotEmpty, orElse: () => '');
    if (submissionId.isEmpty) throw invalidParams();
    final profile = session.agentId;
    if (_withdrawn.contains((call.principal.id, session.id, submissionId))) {
      return _neverArrived(call, session);
    }

    final staged = call.client.sessions.staged;
    final namesFiles = call.has('attachments');
    final takesStaged = !namesFiles && !call.client.namesFiles;
    final files = namesFiles
        ? await namedFiles(call)
        : takesStaged
        ? staged.filesFor(session.id, submissionId)
        : const <Attachment>[];
    final prompt = await readPrompt(
      call,
      session,
      submissionId: submissionId,
      files: files,
    );
    final admission = await call.runtime.prompts.submit(
      prompt,
      by: call.principal,
    );
    if (namesFiles) staged.clear(session.id);
    if (takesStaged) staged.sent(session.id, submissionId, files);
    final asking = call.flag('finite')
        ? AskingMode.never
        : call.flag('clarify_batch')
        ? AskingMode.together
        : null;
    if (asking != null) {
      _questions().askAs(admission.id, asking, by: call.principal);
    }
    return admissionReceipt(admission, profile: profile);
  }

  Future<JsonMap> _sendNext(HermesCall call) async {
    final admission = _named(call, call.session(), call.text('admission_id'));
    if (admission.status == AdmissionStatus.queued && !isOwnInput(admission)) {
      throw refusal('unsupported_control');
    }
    return _receiptOf(call, await call.runtime.prompts.sendNext(admission.id));
  }

  static JsonMap _refuseQueued(HermesCall call) {
    _named(call, call.session(), call.text('admission_id'));
    throw refusal('unsupported_control');
  }

  /// The prompt [admissionId] of [session]. One of another session does not
  /// exist for the caller.
  static Admission _named(
    HermesCall call,
    SessionRecord session,
    String admissionId,
  ) {
    final admission = call.runtime.prompts.find(admissionId);
    final isHere =
        admission != null &&
        (admission.sessionId == session.id ||
            admission.sessionId == call.text('session_id'));
    return isHere ? admission : throw notFound();
  }

  static JsonMap _receiptOf(HermesCall call, Admission admission) =>
      admissionReceipt(admission, profile: admission.agentId);

  JsonMap _receipt(HermesCall call) {
    final admission = _named(call, call.session(), call.text('admission_id'));
    final wantsResult =
        call.flag('include_result') &&
        admission.status == AdmissionStatus.terminal;
    return {
      ..._receiptOf(call, admission),
      if (wantsResult) ...?turnResult(call.runtime, admission),
    };
  }

  /// The user is done with a turn the app was closed in. Nothing is run again.
  Future<JsonMap> _resolveUnknown(HermesCall call) async {
    final admission = _named(call, call.session(), call.text('admission_id'));
    if (admission.generation != call.whole('execution_generation')) {
      throw refusal('stale_generation');
    }
    return _receiptOf(
      call,
      await call.runtime.prompts.resolveUnknown(admission.id, retry: false),
    );
  }

  /// The receipt of a prompt that was cancelled before it came.
  static JsonMap _neverArrived(HermesCall call, SessionRecord session) => {
    'admission_id': '',
    'ref': sessionRef(session.id, profile: session.agentId),
    'sequence': 0,
    'status': 'terminal',
    'outcome': 'cancelled',
    'authority_epoch': call.runtime.identity.authorityEpoch,
    'execution_generation': null,
  };

  void _withdraw(HermesCall call, SessionRecord session, String inputId) {
    _withdrawn.add((call.principal.id, session.id, inputId));
    if (_withdrawn.length > _maxWithdrawn) _withdrawn.remove(_withdrawn.first);
  }

  Future<JsonMap> _cancel(HermesCall call) async {
    final session = call.session();
    final admissionIds = call.optTexts('admission_ids');
    final inputIds = call.optTexts('input_ids');
    final admissionId = call.optText('admission_id');
    final inputId = call.optText('input_id');
    if (admissionIds != null || inputIds != null) {
      if (admissionId != null || inputId != null) throw invalidParams();
      return _cancelAll(call, session, [...?inputIds], [...?admissionIds]);
    }
    if ((admissionId == null) == (inputId == null)) throw invalidParams();
    final Admission admission;
    if (admissionId != null) {
      admission = _named(call, session, admissionId);
    } else {
      if (inputId!.isEmpty) throw invalidParams();
      final known = _find(call, session, inputId);
      if (known == null) {
        _withdraw(call, session, inputId);
        return _neverArrived(call, session);
      }
      admission = known;
    }
    if (!await _withdrawQueued(call.runtime, admission.id)) {
      final now = call.runtime.prompts.find(admission.id)!;
      if (now.status != AdmissionStatus.started) {
        // It is over, or needs `prompt.resolve_unknown`.
        await call.runtime.prompts.cancel(admission.id);
      } else if (now.generation case final generation?) {
        stopTurn(call.runtime, now.sessionId, generation: generation);
      }
    }
    return _receiptOf(call, call.runtime.prompts.find(admission.id)!);
  }

  static Admission? _find(HermesCall call, SessionRecord session, String id) =>
      call.runtime.prompts.findSubmission(
        sessionId: session.id,
        submissionId: id,
        by: call.principal,
      );

  /// False when the prompt does not wait any more.
  static Future<bool> _withdrawQueued(
    ClawRuntime runtime,
    String admissionId,
  ) async {
    try {
      await runtime.prompts.cancel(admissionId);
      return true;
    } on RuntimeRefusal catch (refused) {
      if (refused.reason != RefusalReason.admissionStarted) rethrow;
      return false;
    }
  }

  /// Cancels what waits before it stops what runs, or the end of the turn would
  /// start the next of them.
  Future<JsonMap> _cancelAll(
    HermesCall call,
    SessionRecord session,
    List<String> inputIds,
    List<String> admissionIds,
  ) async {
    final all = [...inputIds, ...admissionIds];
    if (all.isEmpty || all.any((id) => id.isEmpty)) throw invalidParams();
    final runtime = call.runtime;
    final cancelled = <String>{};
    final over = <String>{};
    final targets = <String, String?>{};
    for (final inputId in inputIds) {
      final admission = _find(call, session, inputId);
      if (admission == null) {
        _withdraw(call, session, inputId);
        cancelled.add(inputId);
        over.add(inputId);
      } else {
        targets[admission.id] = inputId;
      }
    }
    for (final id in admissionIds) {
      targets.putIfAbsent(id, () => null);
    }
    final generations = <int>{};
    for (final id in targets.keys) {
      final admission = runtime.prompts.find(id);
      if (admission == null || admission.sessionId != session.id) continue;
      if (admission.status == AdmissionStatus.queued &&
          await _withdrawQueued(runtime, id)) {
        continue;
      }
      final now = runtime.prompts.find(id);
      if (now?.status == AdmissionStatus.started) {
        generations.addAll([?now?.generation]);
      }
    }
    for (final generation in generations) {
      stopTurn(runtime, session.id, generation: generation);
    }
    for (final MapEntry(key: id, value: inputId) in targets.entries) {
      final admission = runtime.prompts.find(id);
      if (inputId == null || admission == null) continue;
      if (admission.status != AdmissionStatus.terminal) continue;
      over.add(inputId);
      if (outcomeName(admission.outcome) == 'cancelled') {
        cancelled.add(inputId);
      }
    }
    return {
      ..._neverArrived(call, session),
      'cancelled_input_ids': cancelled.toList(),
      'terminal_input_ids': over.toList(),
    };
  }
}
