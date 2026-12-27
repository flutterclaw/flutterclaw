import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/store/admission_store.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:fc_runtime/src/store/subagent_store.dart';
import 'package:test/test.dart';

final DateTime _t0 = DateTime.utc(2027, 1, 4, 9);

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);

void main() {
  late StateStore store;
  setUp(() => store = StateStore.memory());
  tearDown(() => store.close());

  void newSession(String id, {String? parentId}) => store.sessions.create(
    NewSession(
      requestId: id,
      parentId: parentId,
      source: parentId == null ? SessionSource.app : SessionSource.subagent,
    ),
    id: id,
    agentId: 'default',
    workspace: '/w',
    principalId: 'owner',
    now: _t0,
  );

  Admission admit(String session, String id, {Principal by = _ana}) =>
      store.admissions.admit(
        PromptSubmission(sessionId: session, submissionId: id, text: id),
        id: id,
        agentId: 'default',
        by: by,
        epoch: 1,
        now: _t0,
      );

  ClaimedPrompt claim(String session, {String turnId = 't'}) =>
      store.admissions.claimNext(session, epoch: 1, turnId: turnId, now: _t0)!;

  test('a claimed prompt knows who sent it', () {
    newSession('s');
    admit('s', 'p');
    final by = claim('s').by;
    expect(by.id, _ana.id);
    expect(by.surface, _ana.surface);
    expect(by.label, _ana.label);
    expect(by.canApprove, _ana.canApprove);
    expect(store.admissions.principalOf('p').id, _ana.id);
  });

  group('What a running turn leaves behind', () {
    setUp(() {
      newSession('s');
      admit('s', 'p');
      claim('s');
    });

    test('notes are taken once, in order', () {
      TurnNote note(String text) => TurnNote(text: text, by: _ana, at: _t0);
      store.admissions
        ..addNote('p', note('one'))
        ..addNote('p', note('two'));
      expect(
        [for (final note in store.admissions.notesOf('p')) note.text],
        ['one', 'two'],
      );
      final taken = store.admissions.takeNotes('p');
      expect(taken, hasLength(2));
      expect(taken.first.by.surface, Surface.directMessage);
      expect(store.admissions.takeNotes('p'), isEmpty);
    });

    test('a started call is remembered until its result is stored', () {
      void start(String id, {required bool hasEffects}) =>
          store.admissions.markToolStarted(
            'p',
            callId: id,
            toolName: 'send',
            hasEffects: hasEffects,
            now: _t0,
          );
      start('a', hasEffects: true);
      start('b', hasEffects: false);
      store.admissions.markToolFinished('p', 'b');
      final call = store.admissions.unfinishedCalls('p').single;
      expect(call.callId, 'a');
      expect(call.toolName, 'send');
      expect(call.hasEffects, isTrue);
      // The same id can come up again later in the turn.
      store.admissions.markToolFinished('p', 'a');
      start('a', hasEffects: false);
      expect(store.admissions.unfinishedCalls('p').single.hasEffects, isFalse);
    });

    test('a kill while suspended is not a failed attempt', () {
      store.admissions.setSuspended('p', suspended: true);
      expect(store.admissions.isSuspended('p'), isTrue);
      store.admissions.requeue('p', countsAsCrash: false);
      final again = claim('s', turnId: 'other');
      expect(again.isResume, isTrue);
      expect(again.turnId, 't');
      expect(store.admissions.isSuspended('p'), isFalse);
      expect(store.admissions.resumesOf('p'), 0);
    });

    test('is gone with the session', () {
      store.admissions.markToolStarted(
        'p',
        callId: 'a',
        toolName: 'send',
        hasEffects: true,
        now: _t0,
      );
      store.sessions.delete('s');
      expect(store.admissions.unfinishedCalls('p'), isEmpty);
    });
  });

  test('waiting prompts move to another session, the running one stays', () {
    newSession('a');
    newSession('b');
    admit('a', 'p1');
    claim('a');
    admit('a', 'p2');
    admit('a', 'p3');
    expect(store.admissions.moveQueued('a', 'b'), 2);
    expect([for (final p in store.admissions.open('a')) p.id], ['p1']);
    expect([for (final p in store.admissions.open('b')) p.id], ['p2', 'p3']);
    // A repeated submission finds its prompt where it is now.
    expect(admit('b', 'p2').wasDuplicate, isTrue);
    expect(claim('b').admission.id, 'p2');
  });

  test('the latest finished prompt tells how a session ended', () {
    newSession('s');
    expect(store.admissions.lastOutcomeOf('s'), isNull);
    admit('s', 'p1');
    claim('s');
    store.admissions.settle('p1', AdmissionOutcome.completed, now: _t0);
    admit('s', 'p2');
    claim('s');
    store.admissions.settle('p2', AdmissionOutcome.failed, now: _t0);
    expect(store.admissions.lastOutcomeOf('s'), AdmissionOutcome.failed);
  });

  test('a session knows when its last turn failed, until the next begins', () {
    DateTime? failedAt() => store.sessions.require('s').failedAt;
    newSession('s');
    admit('s', 'p1');
    claim('s');
    store.admissions.settle('p1', AdmissionOutcome.failed, now: _t0);
    expect(failedAt(), _t0);
    admit('s', 'p2');
    admit('s', 'p3');
    // Taking a message out of the line says nothing about the turn before.
    store.admissions.settle('p3', AdmissionOutcome.cancelled, now: _t0);
    expect(failedAt(), _t0);
    claim('s');
    expect(failedAt(), isNull);
    store.admissions.settle('p2', AdmissionOutcome.interrupted, now: _t0);
    expect(failedAt(), isNull);
  });

  test('a hidden piece becomes the visible answer, and the model still reads '
      'only the piece', () {
    newSession('s');
    final id = store.messages.append(
      's',
      MessageDraft(
        role: 'assistant',
        at: _t0,
        text: 'two',
        displayKind: 'hidden',
      ),
    );
    expect(store.sessions.require('s').messageCount, 0);
    store.messages.reveal(id, text: 'one two', apiText: 'two', finish: 'x');
    final row = store.messages.history('s').single;
    expect(row.message.text, 'one two');
    expect(row.message.displayKind, isNull);
    expect(row.message.finish, 'x');
    expect(row.modelText, 'two');
    expect(store.sessions.require('s').messageCount, 1);
    expect(store.search.messages('one'), hasLength(1));
  });

  test('media left out for the model stay in the conversation', () {
    newSession('s');
    final id = store.messages.append(
      's',
      MessageDraft(
        role: 'user',
        at: _t0,
        text: 'look',
        media: const [
          MediaPart(
            mimeType: 'image/png',
            blob: BlobRef(path: '/data/blobs/ab/abc', sha256: 'abc', bytes: 1),
          ),
        ],
      ),
    );
    expect(store.messages.history('s').single.sendsMedia, isTrue);
    store.messages.omitMedia(id);
    final row = store.messages.history('s').single;
    expect(row.sendsMedia, isFalse);
    expect(row.message.media, hasLength(1));
  });

  test('only a change of the history starts a new generation', () {
    newSession('s');
    final first = store.sessions.require('s');
    final listed = store.sessions.update('s', {'pinned': 1});
    expect(listed.revision, first.revision + 1);
    expect(listed.generation, first.generation);
    final rewritten = store.sessions.update('s', {
      'context_tokens': 0,
    }, rewritesHistory: true);
    expect(rewritten.generation, first.generation + 1);
  });

  test('a frozen prompt knows what it was made from', () {
    newSession('s');
    store.sessions.freeze(
      's',
      system: const SystemPrompt(stable: 'a', context: 'b'),
      toolNames: const ['read'],
      hash: 'h',
      agentDigest: 'agent',
      memoryDigest: 'memory',
    );
    expect(store.sessions.frame('s').agentDigest, 'agent');
    store.sessions.setMemoryDigest('s', 'newer');
    expect(store.sessions.frame('s').memoryDigest, 'newer');
    store.sessions.unfreeze('s');
    final frame = store.sessions.frame('s');
    expect(frame.system, isNull);
    expect(frame.agentDigest, isNull);
    expect(frame.memoryDigest, isNull);
  });

  group('Subagents', () {
    SubagentRow row(String id) => SubagentRow(
      id: id,
      parentSessionId: 'parent',
      parentTurnId: 't',
      parentPrincipal: _ana,
      deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      sessionId: 'child-$id',
      goal: 'goal $id',
      status: 'queued',
      createdAt: _t0,
    );

    setUp(() {
      newSession('parent');
      for (final id in const ['1', '2']) {
        newSession('child-$id', parentId: 'parent');
        store.subagents.add(row(id));
      }
    });

    test('keep for whom they work and where the answer goes', () {
      final found = store.subagents.ofSession('child-1')!;
      expect(found.parentPrincipal.surface, Surface.directMessage);
      expect(found.deliver!.chatId, '7');
      expect(store.subagents.of('parent').map((s) => s.id), {'1', '2'});
    });

    test('are open until their result was handed over', () {
      store.subagents.setStatus('1', 'completed', result: 'done');
      expect(store.subagents.find('1')!.isOver, isTrue);
      expect(store.subagents.find('1')!.result, 'done');
      expect(store.subagents.open, hasLength(2));
      store.subagents.markReported('1');
      expect(store.subagents.open.single.id, '2');
    });

    test('are deleted with the parent', () {
      expect(
        store.sessions.delete('parent'),
        unorderedEquals(['parent', 'child-1', 'child-2']),
      );
      expect(store.subagents.of('parent'), isEmpty);
      expect(store.subagents.open, isEmpty);
    });
  });
}
