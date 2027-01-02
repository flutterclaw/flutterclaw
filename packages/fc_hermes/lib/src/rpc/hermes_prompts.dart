import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../connection/hermes_connection.dart';
import '../unsupported.dart';
import '../wire/events/event.dart' show SideTaskCompleteEvent;
import '../wire/values/admission.dart';
import '../wire/values/capability.dart';
import '../wire/values/prompt_card.dart';
import '../wire/values/session_info.dart' show HermesSessionInfo;

/// Talking to the agent: prompts, corrections, answers and attachments.
final class HermesPrompts {
  HermesPrompts(this._connection);

  /// The server answers an approval only after the command has begun.
  static const Duration _approvalTimeout = Duration(minutes: 5);

  final HermesConnection _connection;

  /// Sends a prompt to a session that is open.
  ///
  /// [submissionId] must be stored with the outgoing message: sending the same
  /// id again after a lost connection never runs the prompt twice on the
  /// current protocol. Older servers have no such protection, so look at the
  /// transcript before repeating there.
  ///
  /// While a turn runs the prompt waits in line, unless [interruptAdmissionId]
  /// names the running one, which is then stopped to make room. Nobody but the
  /// agent sees one that [isHidden], and only the agent reads [forAgent], which
  /// takes the place of the text for this turn.
  ///
  /// With [isDelivered] the answer also goes to the messenger of the session.
  /// Only for one with a [HermesSessionInfo.messenger].
  Future<HermesSubmitResult> submit(
    String sessionId,
    String text, {
    required String submissionId,
    List<HermesAttachment> attachments = const [],
    bool queued = false,
    String? interruptAdmissionId,
    String? goalResume,
    JsonMap? replyTo,
    bool isHidden = false,
    String? forAgent,
    bool isDelivered = false,
    CancelToken? cancel,
  }) async {
    final canonical = _connection.isCanonical;
    final answer = await _connection.callSession(
      'prompt.submit',
      sessionId,
      build: (_) => {
        'text': text,
        if (queued) 'queued': true,
        'goal_resume': ?goalResume,
        'reply_to': ?replyTo,
        if (canonical) ...{
          'submission_id': submissionId,
          'interrupt_admission_id': ?interruptAdmissionId,
          if (isHidden) 'display_kind': 'hidden',
          'api_text': ?forAgent,
          if (isDelivered) 'deliver': true,
          ..._attached(attachments),
          if (_connection.features.batchesClarify) 'clarify_batch': true,
        },
      },
      cancel: cancel,
    );
    if (answer.str('admission_id') == null) {
      return HermesSubmitResult(
        submissionId: submissionId,
        disposition: switch (answer.str('status')) {
          'queued' => SubmitDisposition.queued,
          'steered' => SubmitDisposition.steered,
          'redirected' => SubmitDisposition.redirected,
          'cancelled' => SubmitDisposition.cancelled,
          _ => SubmitDisposition.started,
        },
      );
    }
    final admission = HermesAdmission.fromJson(answer);
    return HermesSubmitResult(
      submissionId: submissionId,
      disposition: admission.status == AdmissionStatus.queued
          ? SubmitDisposition.queued
          : SubmitDisposition.started,
      admission: admission,
    );
  }

  /// Where a prompt stands, also long after it ended.
  Future<HermesAdmission> receipt(
    String sessionId,
    String admissionId, {
    bool includeResult = false,
  }) async => HermesAdmission.fromJson(
    await _canonical('prompt.receipt', sessionId, {
      'admission_id': admissionId,
      if (includeResult) 'include_result': true,
    }),
  );

  /// Takes back a prompt that waits in line. Returns false if it has started
  /// in the meantime; most servers stop it then.
  Future<bool> cancelQueued(String sessionId, String admissionId) async {
    try {
      final receipt = await _canonical('prompt.cancel', sessionId, {
        'admission_id': admissionId,
      });
      return receipt.integer('execution_generation') == null;
    } on RpcError catch (error) {
      if (error.reason == 'admission_started') return false;
      rethrow;
    }
  }

  /// Changes a prompt that waits in line. It becomes a new submission.
  Future<HermesAdmission> replaceQueued(
    String sessionId,
    String admissionId,
    String text, {
    required String submissionId,
    List<HermesAttachment> attachments = const [],
  }) async => HermesAdmission.fromJson(
    await _canonical('prompt.replace_queued', sessionId, {
      'admission_id': admissionId,
      'submission_id': submissionId,
      'text': text,
      ..._attached(attachments),
    }),
  );

  /// Gives a prompt that waits in line to the running turn instead.
  Future<HermesAdmission> steerQueued(
    String sessionId,
    String admissionId,
  ) async => HermesAdmission.fromJson(
    await _canonical('prompt.steer_queued', sessionId, {
      'admission_id': admissionId,
    }),
  );

  /// Lets a prompt that waits in line run next and stops the running turn. Only
  /// for one with [HermesAdmission.canGoNext]: older servers do not know it.
  Future<HermesAdmission> sendQueuedNext(
    String sessionId,
    String admissionId,
  ) async => HermesAdmission.fromJson(
    await _canonical('prompt.send_queued_next', sessionId, {
      'admission_id': admissionId,
    }),
  );

  /// Lets the line move on after an interruption that held it.
  Future<void> resumeQueue(String sessionId) =>
      _canonical('prompt.resume_queue', sessionId);

  /// Closes a prompt whose fate the server does not know after a crash, so
  /// that the next one can start.
  Future<HermesAdmission> resolveUnknown(
    String sessionId,
    HermesAdmission admission,
  ) async => HermesAdmission.fromJson(
    await _canonical('prompt.resolve_unknown', sessionId, {
      'admission_id': admission.id,
      'execution_generation': admission.executionGeneration ?? 0,
    }),
  );

  /// Adds a note to the running turn. The agent reads it after the current
  /// tool.
  Future<HermesCorrection> steer(
    String sessionId,
    String text, {
    List<HermesAttachment> attachments = const [],
  }) => _correct('session.steer', sessionId, text, attachments);

  /// Stops what the running turn does and continues it with [text].
  Future<HermesCorrection> redirect(
    String sessionId,
    String text, {
    List<HermesAttachment> attachments = const [],
  }) => _correct('session.redirect', sessionId, text, attachments);

  Future<HermesCorrection> _correct(
    String method,
    String sessionId,
    String text,
    List<HermesAttachment> attachments,
  ) async {
    int? generation;
    try {
      final answer = await _connection.callSession(
        method,
        sessionId,
        build: (at) => {
          if (_connection.isCanonical)
            'execution_generation': generation = at.generation,
          'text': text,
          if (attachments.isNotEmpty) ..._attached(attachments),
        },
      );
      final status = answer.str('status');
      final delivered = answer.boolean('delivered');
      return HermesCorrection(
        delivered: status != 'rejected' && delivered != false,
        mayHaveArrived:
            _connection.isCanonical &&
            status == 'rejected' &&
            delivered == null,
        status: status,
        submissionId: answer.text('submission_id'),
        executionGeneration: generation,
      );
    } on RpcError catch (error) {
      if (const {
        'execution_not_ready',
        'stale_generation',
        'unsupported_control',
      }.contains(error.reason)) {
        return HermesCorrection(delivered: false, reason: error.reason);
      }
      rethrow;
    }
  }

  /// Asks [question] beside the conversation, which the agent does not hear of,
  /// also while a turn runs. The answer comes as a [SideTaskCompleteEvent] with
  /// the returned id.
  ///
  /// Sent twice, it is asked twice.
  Future<String> askAside(
    String sessionId,
    String question, {
    List<HermesAttachment> attachments = const [],
  }) => _startAside('prompt.btw', sessionId, question, attachments);

  /// Like [askAside], for a [task] that the agent does in a session of its own.
  /// The returned id is also the id of that session.
  Future<String> runInBackground(
    String sessionId,
    String task, {
    List<HermesAttachment> attachments = const [],
  }) => _startAside('prompt.background', sessionId, task, attachments);

  Future<String> _startAside(
    String method,
    String sessionId,
    String text,
    List<HermesAttachment> attachments,
  ) async {
    final answer = await _connection.callSession(
      method,
      sessionId,
      build: (_) => {'text': text, ..._attached(attachments)},
    );
    return answer.requireStr('task_id');
  }

  /// Answers an approval. [include] names the jobs to allow if there are
  /// several; [reason] tells the agent why it was refused.
  ///
  /// Returns false if somebody else had answered already.
  Future<bool> answerApproval(
    ApprovalPrompt prompt,
    ApprovalChoice choice, {
    List<int>? include,
    String? reason,
  }) async {
    if (prompt.requestId case final requestId?) {
      final request = _connection.findRequest(requestId);
      if (request == null || !request.isOpen) return false;
      request.answer({
        'choice': choice.wireName,
        'include': ?include,
        'reason': ?reason,
      });
      return true;
    }
    final canonical = _connection.isCanonical;
    final answer = await _connection.callSession(
      'approval.respond',
      prompt.sessionId,
      build: (at) => {
        'choice': choice.wireName,
        'include': ?include,
        if (canonical) ...{
          'prompt_id': prompt.promptId,
          'execution_generation': prompt.executionGeneration ?? at.generation,
        } else ...{
          'request_id': prompt.promptId,
          'reason': ?reason,
        },
      },
      timeout: _approvalTimeout,
    );
    return canonical
        ? answer.str('status') == 'resolved'
        : (answer.integer('resolved') ?? 0) > 0;
  }

  /// Answers all questions of a prompt at once. [answers] has one text per
  /// question id; join several chosen values with
  /// [ClarifyQuestion.joinAnswers]. Null dismisses the prompt.
  ///
  /// Returns false if somebody else had answered already.
  Future<bool> answerClarify(
    ClarifyPrompt prompt,
    Map<String, String>? answers,
  ) async {
    if (prompt.requestId case final requestId?) {
      final request = _connection.findRequest(requestId);
      if (request == null || !request.isOpen) return false;
      request.answer(
        answers == null
            ? {'outcome': 'cancelled'}
            : {'answers': answers, 'outcome': 'submitted'},
      );
      return true;
    }
    final answer = await _connection.callSession(
      'clarify.respond',
      prompt.sessionId,
      build: (at) => {
        'execution_generation': prompt.executionGeneration ?? at.generation,
        'prompt_id': prompt.promptId,
        'answer': answers == null || answers.isEmpty
            ? ''
            : answers.values.first,
      },
    );
    return answer.str('status') == 'resolved';
  }

  /// Fixes the answer to one of several questions, so that it is safe while
  /// the user thinks about the others, and visible on other clients. Fixing
  /// the last one answers the whole prompt.
  ///
  /// Returns the ids of the questions that are still open, or null if the
  /// prompt is no longer waiting.
  Future<List<String>?> lockAnswer(
    ClarifyPrompt prompt,
    String questionId,
    String answer,
  ) async {
    final requestId = prompt.requestId ?? prompt.promptId;
    final reply = await _connection.call(
      'clarify.lock',
      params: {
        'request_id': requestId,
        'question_id': questionId,
        'answer': answer,
      },
    );
    if (reply.str('status') != 'ok') return null;
    final remaining = reply.strings('remaining');
    if (remaining.isEmpty) _connection.settleRequest(requestId);
    return remaining;
  }

  /// Tells the server that somebody fills in the card of [prompt], so that it
  /// does not go on without an answer meanwhile. Older servers do not know it.
  Future<void> reportActivity(ClarifyPrompt prompt) => _connection.callSession(
    'clarify.activity',
    prompt.sessionId,
    build: (_) => {'request_id': prompt.requestId ?? prompt.promptId},
  );

  /// Approvals that wait in a session, for a client that joins late.
  Future<List<ApprovalPrompt>> pendingApprovals(String sessionId) async {
    final answer = await _connection.callSession('approval.pending', sessionId);
    return [
      for (final item in answer.objects('approvals'))
        ApprovalPrompt.fromJson(item, sessionId: sessionId),
    ];
  }

  /// Stores an image on the server for a prompt.
  Future<HermesAttachment> attachImage(
    String sessionId,
    Uint8List bytes, {
    required String filename,
  }) async => _attachment(
    await _upload('image.attach_bytes', sessionId, {
      'content_base64': base64Encode(bytes),
      'filename': filename,
    }),
    filename: filename,
    fallbackMime: 'image/png',
  );

  /// Stores a sound or a video on the server for a prompt.
  Future<HermesAttachment> attachMedia(
    String sessionId,
    Uint8List bytes, {
    required String filename,
    required String mimeType,
  }) async => _attachment(
    await _upload('media.attach_bytes', sessionId, {
      'content_base64': base64Encode(bytes),
      'filename': filename,
    }),
    filename: filename,
    fallbackMime: mimeType,
  );

  /// Gives a session access to a file from `ApiFiles.uploadFile`. Put the
  /// returned [HermesAttachment.referenceText] into the text of the prompt.
  Future<HermesAttachment> attachUploaded(
    String sessionId,
    HermesAttachment upload,
  ) async => _attachment(
    await _upload('file.attach', sessionId, {
      'path': upload.path,
      'name': ?upload.name,
      'staged_upload': ?upload.stagedUpload,
    }),
    filename: upload.name ?? 'attachment',
    fallbackMime: upload.mimeType,
  );

  /// Stores any other file. It is not attached to the prompt: put the returned
  /// [HermesAttachment.referenceText] into its text. For large files use
  /// `ApiFiles.uploadFile`, which streams, and [attachUploaded].
  Future<HermesAttachment> attachFile(
    String sessionId,
    Uint8List bytes, {
    required String filename,
    required String mimeType,
  }) async => _attachment(
    await _upload('file.attach', sessionId, {
      'data_url': 'data:$mimeType;base64,${base64Encode(bytes)}',
      'name': filename,
    }),
    filename: filename,
    fallbackMime: mimeType,
  );

  Future<JsonMap> _upload(String method, String sessionId, JsonMap params) =>
      _connection.callSession(method, sessionId, build: (_) => params);

  HermesAttachment _attachment(
    JsonMap json, {
    required String filename,
    required String fallbackMime,
  }) {
    if (!json.flag('attached')) {
      throw RpcError(
        4001,
        json.text('message') ?? 'The server did not take the file',
      );
    }
    return HermesAttachment(
      path: json.requireStr('path'),
      mimeType: json.text('mime') ?? fallbackMime,
      name: json.text('name') ?? filename,
      bytes: json.integer('bytes'),
      width: json.integer('width'),
      height: json.integer('height'),
      referenceText: json.text('ref_text'),
    );
  }

  Future<JsonMap> _canonical(
    String method,
    String sessionId, [
    JsonMap params = const {},
  ]) {
    if (!_connection.isCanonical) throw HermesUnsupported(method);
    return _connection.callSession(method, sessionId, build: (_) => params);
  }

  /// The server refuses an empty list.
  static JsonMap _attached(List<HermesAttachment> attachments) => {
    if (attachments.isNotEmpty)
      'attachments': [for (final file in attachments) file.toWire()],
  };
}
