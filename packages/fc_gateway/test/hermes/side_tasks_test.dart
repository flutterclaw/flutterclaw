import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

/// `/background` and `/btw`: work beside a conversation.
void main() {
  late Lab lab;
  late Talk client;
  late String id;

  List<SessionRecord> chats() => lab.phone.runtime.sessions
      .list(const SessionQuery(includeHidden: true))
      .sessions;

  setUp(() async {
    lab = await Lab.open();
    client = await lab.connect();
    id = await client.create({'title': 'Rome'});
    lab.model.says('Take the train.');
    await client.restOf(await client.submit(id, 'How do I get there?'));
  });

  test('a task in the background has its own chat and reports back', () async {
    lab.model.says('Three hotels are free.');
    final started = await client.call('prompt.background', {
      'session_id': id,
      'text': 'Look for hotels',
    });
    final end = await client.event('background.complete');
    expect(end.sessionId, id);
    expect(end.payload, {
      'task_id': started['task_id'],
      'text': 'Three hotels are free.',
    });
    final chat = chats().singleWhere((chat) => chat.id != id);
    expect(chat.id, started['task_id'], reason: 'the result leads there');
    expect(chat.title, 'Look for hotels');
    expect(chat.isHidden, isFalse);
    expect(lab.phone.transcript(id), hasLength(2));
  });

  test('a question beside the chat knows it and leaves no trace', () async {
    lab.model.says('By train.');
    final started = await client.call('prompt.btw', {
      'session_id': id,
      'text': 'What did you say?',
    });
    final end = await client.event('btw.complete');
    expect(end.sessionId, id);
    expect(end.payload, {
      'task_id': started['task_id'],
      'question': 'What did you say?',
      'text': 'By train.',
    });
    final request = lab.model.requests.last;
    expect(request.tools, isEmpty);
    expect('${[for (final m in request.messages) m.text]}', contains('train'));
    await pumpEventQueue();
    expect(chats().map((chat) => chat.id), [id]);
    expect(lab.phone.transcript(id), hasLength(2));
  });

  test('what goes wrong is said', () async {
    lab.model.fails(LlmFailure.billing);
    await client.call('prompt.btw', {'session_id': id, 'text': 'And now?'});
    final end = await client.event('btw.complete');
    expect(
      end.payload['text'],
      'error: There is no credit left at the AI provider.',
    );
  });

  test('without a text or an open chat it is refused', () async {
    final empty = await client.refusalOf('prompt.btw', {
      'session_id': id,
      'text': '  ',
    });
    expect(empty.reason, 'invalid_params');
    final other = await lab.connect();
    final closed = await other.refusalOf('prompt.background', {
      'session_id': id,
      'text': 'x',
    });
    expect(closed.reason, 'permission_denied');
  });
}
