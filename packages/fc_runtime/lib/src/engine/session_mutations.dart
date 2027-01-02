import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/event.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../store/state_store.dart';
import 'notices.dart';
import 'parts.dart';
import 'receipt_codec.dart';
import 'recovery.dart';
import 'subagents.dart';
import 'titles.dart';
import 'tool_memory.dart';

/// [path] as an absolute path inside the [root] of an agent. A relative path
/// starts there. File tools check links again when they use it.
String workspaceWithin(String root, String path) {
  final full = p.normalize(p.isAbsolute(path) ? path : p.join(root, path));
  if (full != p.normalize(root) && !p.isWithin(root, full)) {
    throw invalid('path', 'It is outside the workspace of the agent.');
  }
  return full;
}

/// Applies edits to sessions, each exactly once.
final class SessionMutations {
  SessionMutations(this._kernel);

  static const int _maxTitle = 200;

  final Kernel _kernel;

  StateStore get _store => _kernel.store;

  Future<MutationReceipt> apply(
    SessionMutation mutation, {
    required Principal by,
  }) async {
    if (mutation.requestId.isEmpty) {
      throw invalid('request_id', 'It must not be empty.');
    }
    final change = mutation.change;
    final request = (
      principalId: by.id,
      sessionId: mutation.sessionId,
      requestId: mutation.requestId,
      digest: canonicalJson(changeToJson(change)),
    );
    final known = _store.receipts.find(
      principalId: request.principalId,
      sessionId: request.sessionId,
      requestId: request.requestId,
      digest: request.digest,
    );
    if (known != null) return receiptFromJson(known, change);

    var session = _store.sessions.require(mutation.sessionId);
    _check(mutation, session, by);
    if (change is DeleteSession) {
      await _stopSubagents(session.id);
      session = _store.sessions.require(mutation.sessionId);
      _check(mutation, session, by);
    }
    void save(MutationReceipt receipt) => _store.receipts.save(
      principalId: request.principalId,
      sessionId: request.sessionId,
      requestId: request.requestId,
      digest: request.digest,
      receipt: receiptToJson(receipt),
      now: _kernel.now,
    );

    if (change is CompactSession) {
      return _kernel.turns.compactNow(session.id, change, onCommit: save);
    }
    final events = <void Function()>[];
    final receipt = _store.transaction(() {
      final receipt = _change(session, change, events);
      save(receipt);
      return receipt;
    });
    receipt.deletedIds.forEach(_forget);
    _emitMutated(receipt, session);
    for (final emit in events) {
      emit();
    }
    if (change is RewindSession) await _subagents?.stopDropped(session.id);
    return receipt;
  }

  void _check(SessionMutation mutation, SessionRecord session, Principal by) {
    if (mutation.expectedRevision case final expected?
        when expected != session.revision) {
      throw RuntimeRefusal(
        RefusalReason.revisionConflict,
        detail: 'The session changed in the meantime.',
        revision: session.revision,
        generation: session.generation,
      );
    }
    if (mutation.expectedGeneration case final expected?
        when expected != session.generation) {
      throw RuntimeRefusal(
        RefusalReason.staleGeneration,
        detail: 'The conversation went on in the meantime.',
        revision: session.revision,
        generation: session.generation,
      );
    }
    if (!mutation.change.needsGeneration) return;
    if (mutation.expectedGeneration == null && by.surface != Surface.app) {
      throw invalid(
        'expected_generation',
        'This change must name the generation it is based on.',
      );
    }
    final isBusy =
        _kernel.turns.isRunning(session.id) || _kernel.turns.isHeld(session.id);
    final canWait = switch (mutation.change) {
      CompactSession(:final previewOnly) => previewOnly,
      ChangeModel() => true,
      _ => false,
    };
    if (isBusy && !canWait) {
      throw RuntimeRefusal(
        RefusalReason.sessionBusy,
        detail: 'A turn is running in this session.',
        revision: session.revision,
        generation: session.generation,
      );
    }
  }

  MutationReceipt _change(
    SessionRecord session,
    SessionChange change,
    List<void Function()> events,
  ) {
    switch (change) {
      case ChangeListing():
        return _list(session, change, events);
      case DeleteSession():
        return _delete(session, change);
      case BranchSession():
        return _branch(session, change, events);
      case RewindSession():
        return _rewind(session, change, events);
      case ResetSession():
        return _reset(session, change, events);
      case ChangeModel(:final model, :final effort):
        return _receipt(
          _store.sessions.update(session.id, {
            'model': model?.toString(),
            'reasoning_effort': ?effort?.name,
          }),
          change,
          status: _fromNow(session.id),
        );
      case ChangeEffort(:final effort):
        return _receipt(
          _store.sessions.update(session.id, {
            'reasoning_effort': effort?.name,
          }),
          change,
          status: _fromNow(session.id),
        );
      case ChangeWorkspace(:final path):
        final root = _kernel.agents.find(session.agentId)?.workspace;
        if (root == null) {
          throw const RuntimeRefusal(RefusalReason.notFound, field: 'agent');
        }
        return _receipt(
          _store.sessions.setWorkspace(session.id, workspaceWithin(root, path)),
          change,
        );
      case CompactSession():
        throw StateError('A compaction is not one transaction');
    }
  }

  /// How a choice for the next turn is told: a turn keeps the model it began with.
  MutationStatus _fromNow(String sessionId) =>
      _kernel.turns.isRunning(sessionId)
      ? MutationStatus.deferred
      : MutationStatus.applied;

  static MutationReceipt _receipt(
    SessionRecord session,
    SessionChange change, {
    MutationStatus status = MutationStatus.applied,
    String? targetSessionId,
    int? copiedMessages,
    int? removedMessages,
  }) => MutationReceipt(
    sessionId: session.id,
    revision: session.revision,
    generation: session.generation,
    change: change,
    status: status,
    targetSessionId: targetSessionId,
    copiedMessages: copiedMessages,
    removedMessages: removedMessages,
    messageCount: session.messageCount,
  );

  MutationReceipt _list(
    SessionRecord session,
    ChangeListing change,
    List<void Function()> events,
  ) {
    final title = change.title?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title != null && title.length > _maxTitle) {
      throw invalid('title', 'It is longer than $_maxTitle characters.');
    }
    final columns = <String, Object?>{
      if (title != null && title != (session.title ?? '')) ...{
        // Without a title the session gets one after the next exchange.
        'title': title.isEmpty ? null : title,
        'title_source': title.isEmpty ? null : 'user',
      } else if (title != null && title.isNotEmpty && session.titleIsAutomatic)
        'title_source': 'user',
      if (change.isPinned case final value? when value != session.isPinned)
        'pinned': value ? 1 : 0,
      if (change.isArchived case final value? when value != session.isArchived)
        'archived': value ? 1 : 0,
      if (change.isHidden case final value? when value != session.isHidden)
        'hidden': value ? 1 : 0,
      if (change.detachProject && session.projectId != null)
        'project_id': null
      else if (change.projectId case final value?
          when !change.detachProject && value != session.projectId)
        'project_id': value,
      if (change.isUnread case final value? when value != session.isUnread)
        ...value
            ? {'marked_unread': 1}
            : {'marked_unread': 0, 'last_read_at': _kernel.now.epochSeconds},
    };
    if (change.isUnread == false) {
      events.add(
        () => _kernel.host.notifier.dismiss(replyNoticeId(session.id)),
      );
      if (_store.cron.markSessionRead(session.id)) {
        events.add(
          () => _kernel.changed(Catalog.cron, agentId: session.agentId),
        );
      }
    }
    if (columns.isEmpty) {
      return _receipt(session, change, status: MutationStatus.noop);
    }
    return _receipt(_store.sessions.update(session.id, columns), change);
  }

  MutationReceipt _delete(SessionRecord session, DeleteSession change) {
    if (change.keepPinned && session.isPinned) {
      throw const RuntimeRefusal(
        RefusalReason.sessionPinned,
        detail: 'The session is pinned.',
      );
    }
    final gone = _store.sessions.delete(session.id);
    return MutationReceipt(
      sessionId: session.id,
      revision: session.revision,
      generation: session.generation,
      change: change,
      deletedIds: gone,
    );
  }

  LocalSubagents? get _subagents => switch (_kernel.subagents) {
    final LocalSubagents subagents => subagents,
    _ => null,
  };

  /// The subagents of a session are deleted with it, so they must not be in the
  /// middle of something.
  Future<void> _stopSubagents(String sessionId) async {
    if (_subagents case final subagents?) {
      await _kernel.turns.holding(
        sessionId,
        () => subagents.stopAll(sessionId, reason: StopReason.sessionDeleted),
      );
    }
  }

  void _forget(String id) {
    _kernel.toolBox.forgetSession(id);
    _kernel.host.notifier.dismiss(replyNoticeId(id));
  }

  MutationReceipt _branch(
    SessionRecord session,
    BranchSession change,
    List<void Function()> events,
  ) {
    final through = change.throughMessageId;
    if (through != null && _store.messages.find(session.id, through) == null) {
      throw invalid('message_id', 'No such message in this session.');
    }
    final title = change.title?.trim();
    final branch = _store.sessions.fork(
      session.id,
      newId: _kernel.newSessionId(),
      now: _kernel.now,
      title: title == null || title.isEmpty ? _nextTitle(session.title) : title,
    );
    final copied = _store.messages.copy(
      session.id,
      branch.id,
      throughId: through,
    );
    final created = _store.sessions.require(branch.id);
    events.add(() => _emitCreated(created));
    return _receipt(
      _store.sessions.update(session.id, const {}),
      change,
      targetSessionId: branch.id,
      copiedMessages: copied,
    );
  }

  /// `Trip` becomes `Trip (2)`, and that `Trip (3)`.
  static String? _nextTitle(String? title) {
    if (title == null) return null;
    final match = RegExp(r'^(.*) \((\d{1,4})\)$').firstMatch(title);
    return match == null
        ? '$title (2)'
        : '${match[1]} (${int.parse(match[2]!) + 1})';
  }

  MutationReceipt _rewind(
    SessionRecord session,
    RewindSession change,
    List<void Function()> events,
  ) {
    final message = _store.messages.find(session.id, change.messageId);
    if (message == null || message.role != 'user') {
      throw invalid('message_id', 'Not a message of the user.');
    }
    if (!message.isActive && !message.isCompacted) {
      return _receipt(session, change, status: MutationStatus.noop);
    }
    final ended = Recovery(_kernel)
        .abandon(session.id, fromMessageId: message.id);
    // What they have started answers nothing any more.
    final dropped =
        _subagents?.takeBack(
          session.id,
          _store.messages.turnsFrom(session.id, message.id),
        ) ??
        0;
    if (ended + dropped > 0) {
      events.add(() => _kernel.turns.announce(session.id));
    }
    final removed = _store.messages.rewind(session.id, message.id);
    events.add(() => tellToolsOfHistory(_kernel, session.id));
    // A name of our making goes with the last thing it could be made of.
    final isNameless =
        session.titleIsAutomatic && !Titles(_kernel).hasOpening(session.id);
    return _receipt(
      _store.sessions.update(session.id, {
        // Unknown until the next call.
        'context_tokens': 0,
        if (isNameless) ...{'title': null, 'title_source': null},
      }, rewritesHistory: true),
      change,
      removedMessages: removed,
    );
  }

  MutationReceipt _reset(
    SessionRecord session,
    ResetSession change,
    List<void Function()> events,
  ) {
    if (session.endedAt != null) {
      return _receipt(
        session,
        change,
        status: MutationStatus.noop,
        targetSessionId: _store.sessions.resolve(session.id),
      );
    }
    // Only prompts that have not begun move along. A turn that was cut off
    // belongs to the conversation that ends here.
    Recovery(_kernel).abandon(session.id);
    final next = _store.sessions.reset(
      session.id,
      newId: _kernel.newSessionId(),
      now: _kernel.now,
    );
    final moved = _store.admissions.moveQueued(session.id, next.id);
    events
      ..add(() => _emitCreated(next, replaces: session.id))
      ..add(() => _kernel.toolBox.forgetSession(session.id))
      ..add(() => _kernel.turns.announce(session.id));
    if (moved > 0) {
      events
        ..add(() => _kernel.turns.announce(next.id))
        ..add(_kernel.turns.poke);
    }
    return _receipt(
      _store.sessions.require(session.id),
      change,
      targetSessionId: next.id,
    );
  }

  void _emitMutated(MutationReceipt receipt, SessionRecord before) =>
      _kernel.events.emit(
        (cursor) => SessionMutated(
          cursor: cursor,
          at: _kernel.now,
          agentId: before.agentId,
          sessionId: before.id,
          receipt: receipt,
          session: _store.sessions.find(before.id),
        ),
      );

  void _emitCreated(SessionRecord session, {String? replaces}) =>
      _kernel.events.emit(
        (cursor) => SessionCreated(
          cursor: cursor,
          at: _kernel.now,
          agentId: session.agentId,
          sessionId: session.id,
          session: session,
          replaces: replaces,
        ),
      );
}
