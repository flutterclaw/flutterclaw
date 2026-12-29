import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/files.dart';
import '../../api/timeline.dart';
import '../../ports/outbox.dart';
import '../line.dart';
import 'chat_facts.dart';
import 'chat_page.dart';
import 'command_line.dart';
import 'file_uploads.dart';
import 'handovers.dart';
import 'hermes_chat.dart';
import 'own_gateway.dart';
import 'side_requests.dart';
import 'steering.dart';
import 'transcript.dart';

/// Hands messages over to a Hermes server.
///
/// The server knows a prompt by its submission id, so that sending it twice has
/// one effect. A note to a running turn and a prompt for an older server have
/// nothing like that, see [Handovers].
final class HermesSender implements ChatSender {
  HermesSender(this._around, {required this._chatOf})
    : _uploads = FileUploads(_around.line),
      _steering = Steering(_around.line, _around.handovers);

  static final Logger _log = Logger('fc.client.hermes.sender');

  final ChatSurroundings _around;
  final FileUploads _uploads;
  final Steering _steering;

  /// Messages that this app has handed over as something beside their chat.
  final Set<String> _askedAside = {};

  /// The chat with a session id, if it is open.
  final HermesChat? Function(String sessionId) _chatOf;

  /// The same, if it also shows what the machine has.
  HermesChat? _currentChatOf(ChatRef chat) => switch (_chatOf(chat.chatId)) {
    final open? when open.isCurrent => open,
    _ => null,
  };

  HermesLine get _line => _around.line;
  Handovers get _handovers => _around.handovers;
  HermesPrompts get _prompts => _line.gateway.prompts;

  @override
  Future<String> createChat({
    required String agentId,
    required String requestId,
    CancelToken? cancel,
  }) => _line.attempt(() async {
    final created = await _line.gateway.sessions.create(
      requestId: requestId,
      profile: agentId,
      loadMessages: false,
      cancel: cancel,
    );
    return created.sessionId;
  });

  @override
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) => _line.attempt(
    () => _followed(
      chat,
      cancel,
      (_) =>
          _uploads.upload(chat, file, onProgress: onProgress, cancel: cancel),
    ),
  );

  @override
  Future<void> submit(
    ChatRef chat, {
    required String id,
    required String text,
    required List<JsonMap> files,
    required SendMode mode,
    bool isShared = false,
    String? agreedTo,
    CancelToken? cancel,
  }) => _line.attempt(
    () => _followed(chat, cancel, (state) async {
      await _applyChoice(chat, agreedTo);
      if (_handovers.isFinished(id)) return _finish(id, cancel);
      final others = _handovers.replacedBy(id);
      for (final other in others) {
        if (await _takeOut(chat, other, state.pending)) continue;
        // The agent works on the message under its old name.
        if (identical(other, others.first)) return _finish(id, cancel);
      }
      if (!await _runCommand(chat, id, text, files)) {
        // The next start of the app has no card for it, and has to say so.
        final isAside = _askedAside.contains(id);
        if (isAside && (cancel?.isCancelled ?? false)) return;
        return _finish(id, cancel);
      }
      final prompt = _handovers.promptOf(id);
      final parts = FileUploads.partsOf(prompt?.text ?? text, files);
      final isRepeated = _handovers.isRepeated(id);
      if (isRepeated) {
        final waiting = _chatOf(chat.chatId)?.book.waiting;
        // The chat does not know that any more when the app was closed. The
        // machine can have made a name for the note.
        if (_line.connection.isCanonical) waiting?.setNote(id, isNote: true);
        if (await _hasArrived(chat, id, parts.text)) {
          return _finish(id, cancel);
        }
        // The agent may still be about to read it.
        if (state.isRunning && !_handovers.wasAsked(id)) {
          _handovers.ask(id);
          throw Steering.uncertain;
        }
        waiting?.setNote(id, isNote: false);
      }
      final isNote =
          mode == SendMode.now &&
          state.isRunning &&
          // The answer may go to somebody else, or this one to nobody.
          !state.isInMessenger &&
          files.isEmpty &&
          others.isEmpty &&
          !isRepeated &&
          prompt == null &&
          !text.trimLeft().startsWith('/');
      if (isNote && await _steer(chat, id, parts.text, state.pending, cancel)) {
        return;
      }
      await _submit(
        chat,
        id,
        parts,
        mode,
        state.pending,
        text,
        cancel,
        isShared: isShared,
      );
    }),
  );

  /// Asks what the message [id] asks beside its chat. The machine would not
  /// notice that it is asked again.
  Future<void> _askAside(
    ChatRef chat,
    String id,
    SideKind kind,
    String text,
    List<JsonMap> files,
  ) async {
    final open = _chatOf(chat.chatId)?..askedAside(id);
    final sides = _around.sides;
    if (!_handovers.isRepeated(id)) {
      _handovers.begin(id, lastRow: null);
      _askedAside.add(id);
      await sides.ask(chat, kind, text, files: files, items: open?.itemsNow);
      // Nobody hears the answer.
      if (open == null) sides.of(chat.chatId).lose();
    } else if (!_askedAside.contains(id)) {
      sides.lost(chat, kind, text, items: open?.itemsNow);
    }
  }

  /// The machine has the message [id]. When the connection broke since it was
  /// sent, the outbox does not hear of that and hands it over again.
  void _finish(String id, CancelToken? cancel) {
    _askedAside.remove(id);
    cancel != null && cancel.isCancelled
        ? _handovers.finish(id)
        : _handovers.end(id);
  }

  /// Runs [work] while the session of [chat] is followed, which the server
  /// demands, with its state.
  Future<T> _followed<T>(
    ChatRef chat,
    CancelToken? cancel,
    Future<T> Function(_ChatState state) work,
  ) async {
    final open = _currentChatOf(chat);
    final leases = _line.leases;
    final lease =
        (open == null ? null : leases.share(chat.chatId)) ??
        leases.hold(chat.chatId, profile: chat.agentId, cancel: cancel);
    try {
      final opening = await lease.snapshot;
      return await work(
        open == null
            ? (
                isRunning: opening.isRunning,
                isInMessenger: opening.info.messenger != null,
                pending: opening.pending,
              )
            : (
                isRunning: open.isRunning,
                isInMessenger: open.facts.messenger != null,
                pending: open.facts.pending,
              ),
      );
    } finally {
      lease.release();
    }
  }

  /// Takes [other] out of the line, because another message says the same.
  /// Returns false if the agent works on it already.
  Future<bool> _takeOut(
    ChatRef chat,
    HermesAdmission other,
    List<HermesAdmission> pending,
  ) async {
    if (other.status == AdmissionStatus.queued) {
      if (pending.working?.id == other.id) return false;
      return _prompts.cancelQueued(chat.chatId, other.id);
    }
    try {
      await _prompts.resolveUnknown(chat.chatId, other);
    } on RpcError catch (error) {
      _log.info('A lost message was settled already: ${error.reason}');
    }
    return true;
  }

  /// Runs the message [id] if it is a command that had to wait for its chat.
  /// Returns false if there is nothing to tell the agent.
  Future<bool> _runCommand(
    ChatRef chat,
    String id,
    String line,
    List<JsonMap> files,
  ) async {
    if (!_handovers.isCommand(id)) return true;
    final (:name, :rest) = CommandLine.parse(line);
    if (SideRequests.kindOf(name) case final kind?) {
      await _askAside(chat, id, kind, rest, files);
      return false;
    }
    final HermesCommandResult result;
    try {
      result = await CommandLine.run(_line, chat.chatId, line);
    } on RpcError catch (error) {
      if (error.reason != 'unsupported_command') rethrow;
      // It only looks like one.
      return true;
    }
    final open = _chatOf(chat.chatId);
    if (result.prompt case final prompt?) {
      _handovers.setPrompt(id, prompt);
      open?.showResult(result);
      return true;
    }
    open?.commandRan(id, result);
    return false;
  }

  Future<void> _submit(
    ChatRef chat,
    String id,
    PromptParts parts,
    SendMode mode,
    List<HermesAdmission> pending,
    String typed,
    CancelToken? cancel, {
    required bool isShared,
  }) async {
    final stops = _handovers.stoppedBy(id);
    final prompt = _handovers.promptOf(id);
    // The gateway of this app keeps the line that was typed beside what a
    // command made of it. Hermes finds the line in the prompt by itself, and
    // would forget the rest after one turn.
    final showsTyped = prompt != null && _line.connection.isOfThisApp;
    final isKnownAgain = _line.connection.isCanonical;
    final waiting = _chatOf(chat.chatId)?.book.waiting;
    if (isKnownAgain) {
      _handovers.sendPrompt(id);
    } else {
      final before = await _lastRow(chat);
      cancel?.throwIfCancelled();
      _handovers.begin(id, lastRow: before);
      waiting?.setUnclear(id, isUnclear: true);
    }
    final HermesSubmitResult answer;
    try {
      answer = await _prompts.submit(
        chat.chatId,
        showsTyped ? typed : parts.text,
        forAgent: showsTyped ? parts.text : null,
        submissionId: id,
        attachments: parts.attachments,
        goalResume: prompt?.goal,
        queued: mode == SendMode.afterThis,
        isDelivered: isShared,
        interruptAdmissionId: stops == pending.working?.id ? stops : null,
        cancel: cancel,
      );
    } on RpcError {
      if (!isKnownAgain) {
        _handovers.end(id);
        waiting?.setUnclear(id, isUnclear: false);
      }
      rethrow;
    }
    _finish(id, cancel);
    if (answer.admission?.status == AdmissionStatus.finished) {
      // An earlier attempt had reached the machine.
      unawaited(_chatOf(chat.chatId)?.wasFinished(id));
    }
  }

  /// Gives [text] to the turn that runs. Returns false if that is over: then it
  /// has to become a prompt.
  Future<bool> _steer(
    ChatRef chat,
    String id,
    String text,
    List<HermesAdmission> pending,
    CancelToken? cancel,
  ) async {
    final shown = _chatOf(chat.chatId);
    shown?.book.waiting.setNote(id, isNote: true);
    try {
      final (:outcome, :generation, :storedAs) = await _steering.steer(
        chat.chatId,
        id: id,
        text: text,
        working: pending.working?.id,
        lastRow: () => _lastRow(chat),
        cancel: cancel,
      );
      if (outcome != NoteOutcome.refused) _finish(id, cancel);
      if (outcome == NoteOutcome.delivered) {
        shown == null
            ? ChatPage.addNote(
                _around.memory,
                chat,
                id: id,
                text: text,
                at: _around.clock.now(),
                turn:
                    generation == null ||
                        generation == pending.working?.executionGeneration
                    ? pending.working?.id
                    : null,
              )
            : shown.noteSteering(
                id,
                generation: generation,
                storedAs: storedAs,
              );
        return true;
      }
      shown?.book.waiting.setNote(id, isNote: false);
      return outcome == NoteOutcome.queued;
    } on RpcError {
      shown?.book.waiting.setNote(id, isNote: false);
      rethrow;
    }
  }

  Transcript _transcriptOf(ChatRef chat) =>
      Transcript(_line, sessionId: chat.chatId, profile: chat.agentId);

  Future<int?> _lastRow(ChatRef chat) async =>
      _currentChatOf(chat)?.book.stretches.lastRow ??
      (await _transcriptOf(chat).read(limit: 1)).rows.lastOrNull?.rowId;

  /// Whether the conversation has the message [id], which says [text].
  Future<bool> _hasArrived(ChatRef chat, String id, String text) async {
    final known = _handovers.rowBefore(id);
    final before = known ?? 0;
    final said = text.trim();
    // A turn can have stored many rows since then.
    final page = await _transcriptOf(chat).readBack(
      (rows) => known == null || (RowPage(rows).firstRow ?? 0) <= known,
    );
    return page.rows.any(
      (row) =>
          row.role == 'user' &&
          (row.rowId ?? 0) > before &&
          // Notes that are read together are stored as one.
          '\n${row.text.trim()}\n'.contains('\n$said\n'),
    );
  }

  /// Sets what was chosen for [chat] before it had its first message.
  /// [agreedTo] is the question about it that the user said yes to.
  Future<void> _applyChoice(ChatRef chat, String? agreedTo) async {
    final choices = _around.choices;
    for (final temporary in [...choices.chats]) {
      final first = ChatRef(
        machineId: chat.machineId,
        agentId: chat.agentId,
        chatId: temporary,
      );
      if (_around.outbox.refOf(first).value != chat) continue;
      await choices.apply(
        temporary,
        _line.gateway.sessions.changes,
        chat.chatId,
        agreedTo: agreedTo,
      );
    }
  }
}

typedef _ChatState = ({
  bool isRunning,
  bool isInMessenger,
  List<HermesAdmission> pending,
});
