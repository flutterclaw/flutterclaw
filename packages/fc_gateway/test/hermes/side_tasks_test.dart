import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show FakeTool;
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/'
    'PchI7wAAAABJRU5ErkJggg==';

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

  test('a question beside the chat is told what it cannot see', () async {
    Future<String> asked() async {
      int answers() =>
          client.types.where((type) => type == 'btw.complete').length;
      final before = answers();
      lab.model.says('At ten.');
      await client.call('prompt.btw', {
        'session_id': id,
        'text': 'When does the museum open?',
      });
      await lab.phone.until(() => answers() > before);
      return lab.model.requests.last.messages.last.text;
    }

    expect(await asked(), contains('If the conversation does not say it'));
    lab.phone.runtime.tools.register(
      FakeTool(
        'opening_hours',
        handler: (_, _) async =>
            const ToolResult(text: 'The museum opens at ten.'),
      ),
    );
    lab.model
      ..calls('opening_hours')
      ..says('${'word ' * 1200}the end');
    await client.restOf(await client.submit(id, 'Look it up'));
    final question = await asked();
    expect(question, contains('The museum opens at ten.'));
    expect(question, contains('the end'));
    expect(question, contains('You see only a part of the conversation.'));
  });

  test('a question beside the chat ends with the app', () async {
    lab.model.hangs();
    await client.call('prompt.btw', {'session_id': id, 'text': 'And now?'});
    await lab.phone.until(() => lab.model.requests.length == 2);
    await lab.reopen(isCrash: true);
    await pumpEventQueue();
    expect(chats().map((chat) => chat.id), [id]);
    expect(lab.model.requests, hasLength(2), reason: 'nobody hears an answer');
  });

  test('a task from the chat of a routine is a chat of the user', () async {
    final routine = await lab.phone.runtime.sessions.create(
      const NewSession(requestId: 'run', source: SessionSource.cron),
      by: Principal.owner,
    );
    await client.call('session.resume', {'session_id': routine.id});
    lab.model.says('Done.');
    final started = await client.call('prompt.background', {
      'session_id': routine.id,
      'text': 'Look for hotels',
    });
    await client.event('background.complete');
    final chat = chats().singleWhere((chat) => chat.id == started['task_id']);
    expect(chat.source, SessionSource.app, reason: 'lists show it');
  });

  test('files go along, also those that only the text names', () async {
    final note = await client.call('file.attach', {
      'session_id': id,
      'name': 'notes.txt',
      'data_url':
          'data:text/plain;base64,${base64Encode(utf8.encode('Buy milk'))}',
    });
    final picture = await client.call('image.attach_bytes', {
      'session_id': id,
      'content_base64': _pixel,
      'filename': 'dot.png',
    });
    for (final (method, event) in [
      ('prompt.btw', 'btw.complete'),
      ('prompt.background', 'background.complete'),
    ]) {
      lab.model.says('Milk.');
      await client.call(method, {
        'session_id': id,
        'text': '${note['ref_text']}\n\nWhat do I need?',
        'attachments': [
          {'path': picture['path'], 'mime': 'image/png'},
        ],
      });
      final end = await client.event(event);
      expect(end.payload['text'], 'Milk.');
      final asked = lab.model.requests.last.messages.last;
      expect(asked.text, isNot(contains('/media/')));
      expect(asked.text, contains('Buy milk'));
      expect(asked.parts.whereType<MediaPart>(), hasLength(1));
    }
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
