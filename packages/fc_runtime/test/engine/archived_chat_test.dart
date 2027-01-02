import 'dart:async';

import 'support/engine.dart';

/// Who brings back a chat that was archived.
void main() {
  late TestEngine engine;
  late String chat;

  const ana = Principal(id: 'whatsapp:ana', surface: Surface.directMessage);
  const ben = Principal(id: 'whatsapp:ben', surface: Surface.group);

  var requests = 0;
  Future<MutationReceipt> archive({bool isArchived = true, int? revision}) =>
      engine.sessions.mutate(
        SessionMutation(
          sessionId: chat,
          requestId: 'archive-${requests++}',
          change: ChangeListing(isArchived: isArchived),
          expectedRevision: revision,
        ),
        by: Principal.owner,
      );

  bool isArchived() => engine.sessions.find(chat)!.isArchived;

  setUp(() async {
    engine = TestEngine();
    chat = (await engine.newSession()).id;
  });

  for (final (name, by) in [
    ('the owner in the app', Principal.owner),
    (
      'the owner with another client',
      const Principal(id: 'desktop', surface: Surface.client, canApprove: true),
    ),
    (
      'the owner in a messenger',
      const Principal(
        id: 'telegram:owner',
        surface: Surface.directMessage,
        canApprove: true,
      ),
    ),
    ('somebody in a direct chat', ana),
  ]) {
    test('$name does', () async {
      await archive();
      final told = engine.kernel.events.stream.firstWhere(
        (event) =>
            event is SessionStateChanged &&
            event.sessionId == chat &&
            !event.session.isArchived,
      );
      await engine.submit(chat, 'Is it still free?', by: by);
      expect(isArchived(), isFalse, reason: 'with the prompt, not the answer');
      await told;
    });
  }

  for (final (name, by, isHidden) in [
    ('a group', ben, false),
    (
      'the owner in a group',
      const Principal(
        id: 'whatsapp:owner',
        surface: Surface.group,
        isOwnerInGroup: true,
      ),
      false,
    ),
    ('another agent', const Principal(id: 'x', surface: Surface.peer), false),
    ('a routine', Principal.system, false),
    ('what no person wrote', Principal.owner, true),
  ]) {
    test('$name does not', () async {
      await archive();
      await engine.ask(chat, 'News', by: by, isHidden: isHidden);
      expect(isArchived(), isTrue);
    });
  }

  test('a turn that ran already does not', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    engine.llm.fallback = (request) async* {
      started.complete();
      await gate.future;
      yield* FakeLlm.say('It is free.')(request);
    };
    final admission = await engine.submit(chat, 'Look it up', by: ana);
    await started.future;
    await archive();
    gate.complete();
    await engine.turnEnd(admission.id);
    expect(isArchived(), isTrue);
  });

  test('the same message that comes once more does not', () async {
    await engine.submit(chat, 'Hi', by: ana, submissionId: 'one');
    await archive();
    await engine.submit(chat, 'Hi', by: ana, submissionId: 'one');
    expect(isArchived(), isTrue);
  });

  test('taking the archiving back is quiet when the chat is back', () async {
    await archive();
    await engine.ask(chat, 'Hi', by: ana);
    final receipt = await archive(isArchived: false);
    expect(receipt.status, MutationStatus.noop);
    expect(isArchived(), isFalse);
  });
}
