import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/encode/session_rows.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

/// `session.mutate`, operation by operation.
void main() {
  late Lab lab;
  late Talk client;
  late String id;

  Future<void> say(String sessionId, String text, String answer) async {
    lab.model.says(answer);
    await client.restOf(await client.submit(sessionId, text));
  }

  setUp(() async {
    lab = await Lab.open();
    client = await lab.connect();
    id = await client.create({'title': 'Rome'});
    await say(id, 'Question 1', 'Answer 1.');
    await say(id, 'Question 2', 'Answer 2.');
  });

  const now = {'expected_generation': 2};

  test(
    'a change is made once, and every client of the session hears of it',
    () async {
      final other = await lab.connect();
      await other.call('session.resume', {'session_id': id});
      final request = lab.mutation(id, 'rename', {'title': 'Paris'});
      final receipt = await client.call('session.mutate', request);
      expect(receipt['operation'], 'rename');
      expect(receipt['title'], 'Paris');
      expect(receipt['revision'], (request['expected_revision']! as int) + 1);
      expect(await client.call('session.mutate', request), receipt);
      final heard = await other.event('session.updated');
      expect(heard.payload['title'], 'Paris');
      expect(heard.payload['revision'], receipt['revision']);
      expect(
        (await client.call('session.info', {'session_id': id}))['title'],
        'Paris',
      );
    },
  );

  test('a change of an old state is refused with the new one', () async {
    final request = lab.mutation(id, 'rename', {'title': 'Paris'});
    await lab.change(client, id, 'archive', {'archived': true});
    final refused = await client.refusalOf('session.mutate', request);
    expect(refused.code, 4001);
    expect(refused.reason, 'revision_conflict');
    expect(
      refused.data['revision'],
      request['expected_revision']! as int > 0
          ? (request['expected_revision']! as int) + 1
          : 1,
    );
    expect(refused.data['execution_generation'], 2);
  });

  test('the listing of a session', () async {
    final answer = await lab.change(client, id, 'sidebar', {
      'pinned': true,
      'unread': true,
      'project_membership': {'state': 'auto'},
    });
    expect(answer['operation'], 'sidebar');
    final session = lab.phone.runtime.sessions.find(id)!;
    expect(session.isPinned, isTrue);
    expect(session.isUnread, isTrue);
    await lab.change(client, id, 'archive', {'archived': true});
    expect(lab.phone.runtime.sessions.find(id)!.isArchived, isTrue);
  });

  test('another model and another effort', () async {
    await lab.change(client, id, 'model', {
      'model': 'other-model',
      'provider': 'fake',
    }, now);
    await lab.change(client, id, 'reasoning', {'effort': 'high'}, now);
    final settings = await client.event(
      'session.info',
      where: (event) =>
          event.payload['model'] == 'other-model' &&
          event.payload['reasoning_effort'] == 'high',
    );
    expect(settings.sessionId, id);
    await say(id, 'Question 3', 'Answer 3.');
    expect(lab.model.requests.last.models.first.model, 'other-model');
  });

  test('a model that trains on chats needs a yes', () async {
    const beam = {'model': 'beam-contributor', 'provider': 'fake'};
    final asked = await lab.change(client, id, 'model', beam, now);
    expect(asked['status'], 'confirmation_required');
    expect(asked['confirm_message'], contains('train its models'));
    String? model() => lab.phone.runtime.sessions.find(id)!.model?.model;
    expect(model(), isNull);
    // Only the yes to this question counts.
    final other = await lab.change(client, id, 'model', {
      ...beam,
      'confirm': 'yes',
    }, now);
    expect(other['confirm'], asked['confirm']);
    expect(model(), isNull);
    final request = lab.mutation(id, 'model', {
      ...beam,
      'confirm': asked['confirm'],
    }, now);
    final receipt = await client.call('session.mutate', request);
    expect(model(), 'beam-contributor');
    expect(await client.call('session.mutate', request), receipt);
  });

  test('another folder', () async {
    await lab.change(client, id, 'workspace', {'cwd': '/workspace/trip'}, now);
    final info = await client.call('session.info', {'session_id': id});
    expect(info['cwd'], '/workspace/trip');
    for (final folder in ['/etc', '/workspace/../etc', '/data/user/0/app']) {
      final refused = await client.refusalOf(
        'session.mutate',
        lab.mutation(id, 'workspace', {'cwd': folder}, now),
      );
      expect(refused.code, 4001, reason: folder);
    }
  });

  test('a branch opens at once', () async {
    final answer = await lab.change(client, id, 'branch', const {}, now);
    final branch = answer.str('branched_session_id')!;
    expect(answer['copied_messages'], 4);
    await say(branch, 'Another question', 'Another answer.');
    expect(
      client.eventsOf(branch).map((event) => event.type),
      contains('message.complete'),
    );
    expect(lab.phone.transcript(id), hasLength(4));
    expect(lab.phone.transcript(branch), hasLength(6));

    // With one, clients take the two chats for parts of the same.
    final runtime = lab.phone.runtime;
    final row = sessionRow(runtime, runtime.sessions.find(branch)!);
    expect(row['parent_session_id'], id);
    expect(row, isNot(contains('_lineage_root_id')));
  });

  test('going back to a question', () async {
    final messages = (await client.call('session.resume', {
      'session_id': id,
    })).objects('messages');
    final answer = await lab.change(client, id, 'rewind', {
      'target_message_id': messages[2]['id'],
    }, now);
    expect(answer['rewound_count'], 2);
    expect(answer.object('target_message')!['content'], 'Question 2');
    expect(answer['new_head_id'], messages[1]['id']);
    expect(lab.phone.transcript(id), hasLength(2));
    final wrong = await client.refusalOf(
      'session.mutate',
      lab.mutation(id, 'rewind', {'target_message_id': messages[1]['id']}, now),
    );
    expect(wrong.data['field'], 'target_message_id');
  });

  test('a summary, or only what it would do', () async {
    // The latest messages are kept as they are; these are too long for that.
    for (var i = 0; i < 2; i++) {
      await say(id, 'Tell me about Rome. ' * 5000, 'It is old. ' * 5000);
    }
    const now = {'expected_generation': 4};
    final typed = {'focus': 'the hotel --preview'};
    final preview = await lab.change(client, id, 'compress', typed, now);
    expect(preview, {
      ...preview,
      'status': 'preview',
      'lines': ['Messages that would be summarized: 7'],
      'head_count': 7,
      'tail_count': 1,
      'message_count': 8,
    });
    expect(lab.phone.transcript(id), hasLength(8));
    for (final (words, reason) in [
      ('--aggressive', 'unsupported_compress_options'),
      ('here 3', 'unsupported_control'),
      ('--keep=2', 'unsupported_control'),
    ]) {
      final refused = await client.refusalOf(
        'session.mutate',
        lab.mutation(id, 'compress', {'focus': words}, now),
      );
      expect(refused.reason, reason, reason: words);
    }
    final writes = lab.model.aside[LlmPurpose.compaction]!;
    lab.model.aside[LlmPurpose.compaction] = FakeLlm.fail(
      LlmFailure.overloaded,
    );
    final failed = await lab.change(client, id, 'compress', {
      'focus': 'the hotel',
    }, now);
    expect(failed['status'], 'noop');
    expect(failed['message_count'], 8);
    expect(failed['summary'], {
      'noop': true,
      'aborted': true,
      'headline':
          'Nothing was summarized, and the chat stays as it was. The AI '
          'provider is overloaded. This usually passes within a minute.',
    });
    lab.model.aside[LlmPurpose.compaction] = writes;
    lab.model.says('## Goal\nA trip to Rome.');
    final goesOn = Completer<void>();
    final usual = lab.model.aside[LlmPurpose.compaction]!;
    lab.model.aside[LlmPurpose.compaction] = (request) async* {
      await goesOn.future;
      yield* usual(request);
    };
    final writing = lab.change(client, id, 'compress', {
      'focus': 'the hotel',
    }, now);
    // Whoever opens the chat meanwhile does not wait for it.
    expect(
      await client.call('session.control.read', {'session_id': id}),
      contains('control'),
    );
    goesOn.complete();
    final done = await writing;
    expect(done['summary'], {
      'noop': false,
      'headline': 'Messages summarized: 7',
    });
    final again = await lab.change(client, id, 'compress', const {}, {
      'expected_generation': done['execution_generation'],
    });
    expect(again['status'], 'noop');
    expect(again['summary'], {
      'noop': true,
      'headline': 'There is nothing to summarize yet.',
    });
  });

  test('starting over, and the clients of the old one go along', () async {
    final answer = await lab.change(client, id, 'reset', const {}, now);
    final next = answer.str('target_session_id')!;
    expect(next, isNot(id));
    await client.call('session.resume', {'session_id': next});
    await say(next, 'Fresh', 'Start.');
    expect(lab.phone.transcript(next), hasLength(2));
  });

  test('deleting, and asking twice', () async {
    final request = lab.mutation(id, 'delete', const {}, now);
    final answer = await client.call('session.mutate', request);
    expect(answer['deleted_ids'], [id]);
    expect(await client.call('session.mutate', request), answer);
    final refused = await client.refusalOf('session.resume', {
      'session_id': id,
    });
    expect(refused.reason, 'not_found');
  });

  test('nothing changes under a running turn', () async {
    lab.model.hangs(first: 'I');
    final receipt = await client.submit(id, 'Question 3');
    await client.event(
      'message.delta',
      where: (event) => event.payload['text'] == 'I',
    );
    for (final operation in ['reset', 'rewind', 'delete', 'compress']) {
      final refused = await client.refusalOf(
        'session.mutate',
        lab.mutation(
          id,
          operation,
          operation == 'rewind' ? {'target_message_id': 1} : const {},
          {'expected_generation': 3},
        ),
      );
      expect(refused.reason, 'session_busy', reason: operation);
    }
    // A name can change at any time.
    await lab.change(client, id, 'rename', {'title': 'Now'});
    // So can the model: the answer goes on, and the next one comes from it.
    final other = {'model': 'other-model', 'provider': 'fake'};
    final picked = await lab.change(client, id, 'model', other, {
      'expected_generation': 3,
    });
    expect(picked, {...picked, ...other, 'status': 'deferred'});
    final told = await client.event(
      'session.updated',
      where: (event) => event.payload['operation'] == 'model',
    );
    expect(told.payload, isNot(contains('status')));
    expect(
      await lab.change(
        client,
        id,
        'reasoning',
        {'effort': 'high'},
        {'expected_generation': 3},
      ),
      containsPair('status', 'deferred'),
    );
    await client.call('session.interrupt', {
      'session_id': id,
      'execution_generation': 3,
    });
    await client.endOf(receipt);
  });

  test('every payload is checked', () async {
    final before = lab.phone.runtime.sessions.find(id)!.revision;
    for (final (operation, payload, more, reason)
        in <(String, JsonMap, JsonMap, String)>[
          ('fly', {}, now, 'invalid_params'),
          ('import', {}, now, 'unsupported_control'),
          ('rename', {}, now, 'invalid_params'),
          ('rename', {'title': 'x', 'colour': 'red'}, now, 'invalid_params'),
          ('archive', {'archived': 'yes'}, now, 'invalid_params'),
          ('sidebar', {}, now, 'invalid_params'),
          (
            'sidebar',
            {
              'project_membership': {'state': 'assigned', 'project_id': 'p'},
            },
            now,
            'invalid_project',
          ),
          ('model', {'model': ''}, now, 'invalid_params'),
          ('model', {'model': 'x'}, {}, 'invalid_params'),
          ('reasoning', {'effort': 'extreme'}, now, 'invalid_params'),
          ('compress', {'partial': true}, now, 'unsupported_control'),
          ('rewind', {'target_message_id': -1}, now, 'invalid_params'),
          ('rewind', {'target_message_id': 999}, now, 'invalid_params'),
          ('reset', {'x': 1}, now, 'invalid_params'),
          ('reset', {}, {'expected_generation': 1}, 'stale_generation'),
        ]) {
      final refused = await client.refusalOf(
        'session.mutate',
        lab.mutation(id, operation, payload, more),
      );
      expect(refused.reason, reason, reason: '$operation $payload: $refused');
    }
    expect(lab.phone.runtime.sessions.find(id)!.revision, before);
  });
}
