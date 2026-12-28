import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

/// The smallest picture there is.
const String _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
    '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  late Lab lab;
  late Talk client;
  late String id;

  setUp(() async {
    lab = await Lab.open();
    client = await lab.connect();
    id = await client.create();
  });

  Iterable<MediaPart> pictures() => lab.model.requests.last.messages
      .where((message) => message.role == LlmRole.user)
      .last
      .parts
      .whereType<MediaPart>();

  Future<JsonMap> attach([JsonMap more = const {}]) =>
      client.call('image.attach_bytes', {
        'session_id': id,
        'content_base64': _pixel,
        'filename': r'C:\pictures\me.png',
        ...more,
      });

  test('a picture waits for the next prompt, and only for that', () async {
    final row = await attach();
    expect(row['attached'], isTrue);
    expect(row['name'], 'me.png');
    expect(row['count'], 1);
    expect(row['path'], startsWith('/media/'));
    expect((await attach())['count'], 2);
    lab.model
      ..says('Two.')
      ..says('None.');
    await client.ask(id, 'What is this?');
    expect(pictures(), hasLength(2));
    await client.ask(id, 'And now?');
    expect(pictures(), isEmpty);
  });

  test('a prompt that is sent again has its files again', () async {
    await attach();
    final gate = lab.model.waits();
    final first = await client.submit(id, 'Look', id: 'p1');
    final again = await client.submit(id, 'Look', id: 'p1');
    expect(again['admission_id'], first['admission_id']);
    await gate.reached;
    gate.open();
    await client.endOf(first);
    expect(pictures(), hasLength(1));
  });

  test('a client that names its files sends exactly those', () async {
    final desktop = await lab.connect(kind: 'desktop');
    await desktop.call('session.resume', {'session_id': id});
    final row = await desktop.call('image.attach_bytes', {
      'session_id': id,
      'content_base64': _pixel,
      'filename': 'me.png',
    });
    lab.model
      ..says('One.')
      ..says('None.');
    await desktop.ask(id, 'Without');
    expect(pictures(), isEmpty);
    await desktop.ask(
      id,
      'With',
      more: {
        'attachments': [
          {'path': row['path'], 'mime': row['mime']},
        ],
      },
    );
    expect(pictures(), hasLength(1));
  });

  test('a mention of a file brings the file', () async {
    final row = await client.call('file.attach', {
      'session_id': id,
      'name': 'notes.txt',
      'data_url':
          'data:text/plain;base64,${base64Encode(utf8.encode('Buy milk'))}',
    });
    expect(row['uploaded'], isTrue);
    final again = await client.call('file.attach', {
      'session_id': id,
      'path': row['path'],
    });
    expect(again['ref_text'], row['ref_text']);
    lab.model.says('Milk.');
    await client.ask(id, 'Read ${row['ref_text']} please');
    final prompt = lab.model.requests.last.messages.last;
    expect(prompt.text, isNot(contains('/media/')));
    final snapshot = await client.call('session.resume', {'session_id': id});
    expect('${snapshot.objects('messages').first}', contains('/notes.txt'));
    // A terminal that looks on shows the text and nothing else.
    await attach();
    await client.ask(id, 'And ${row['ref_text']} with this');
    final start = client.events.lastWhere((e) => e.type == 'message.start');
    expect(
      start.payload['user_text'],
      allOf(
        startsWith('And notes.txt with this\n\n@file:/media/'),
        endsWith('/notes.txt'),
      ),
    );
    expect(start.payload['user_attachment_refs'], [
      startsWith('@image:/media/'),
    ]);
  });

  test('bytes that came count more than a file with the same path', () async {
    await lab.phone.runtime.files.write(
      'default',
      'plan.txt',
      utf8.encode('Of the phone'),
    );
    Future<JsonMap> send(String? text) => client.call('file.attach', {
      'session_id': id,
      'path': '/workspace/plan.txt',
      'name': 'plan.txt',
      if (text != null)
        'data_url': 'data:text/plain;base64,${base64Encode(utf8.encode(text))}',
    });
    for (final own in [null, 'Of the phone']) {
      final row = await send(own);
      expect(row['path'], '/workspace/plan.txt');
      expect(row['uploaded'], isFalse);
    }
    // One is as long as the file here.
    for (final other in ['Of my laptop', 'Of the computer']) {
      final row = await send(other);
      expect(row['uploaded'], isTrue);
      expect(row['path'], startsWith('/media/'));
    }
  });

  test('what is no file is refused', () async {
    final wrong = <(String, JsonMap)>[
      ('image.attach_bytes', {'content_base64': '***'}),
      (
        'image.attach_bytes',
        {
          'content_base64': base64Encode([1, 2, 3]),
        },
      ),
      ('image.attach_bytes', {}),
      ('media.attach_bytes', {'content_base64': _pixel, 'filename': 'x.exe'}),
      ('file.attach', {'path': '/etc/passwd'}),
      ('file.attach', {'path': '/workspace/../../secret'}),
      ('file.attach', {'data_url': 'data:text/plain;base64,***'}),
      (
        'file.attach',
        {
          'staged_upload': {'id': 'x'},
        },
      ),
    ];
    for (final (method, params) in wrong) {
      final refused = await client.refusalOf(method, {
        'session_id': id,
        ...params,
      });
      expect(refused.code, 4001, reason: '$method $params');
    }
    final stranger = await lab.connect();
    final refused = await stranger.refusalOf('image.attach_bytes', {
      'session_id': id,
      'content_base64': _pixel,
    });
    expect(refused.data['field'], 'subscription');
  });

  test('no more than ten wait', () async {
    for (var count = 1; count <= 10; count++) {
      expect((await attach())['count'], count);
    }
    final refused = await client.refusalOf('image.attach_bytes', {
      'session_id': id,
      'content_base64': _pixel,
    });
    expect(refused.reason, 'invalid_params');
  });

  test('paths of the phone never leave it', () async {
    final home = lab.phone.home;
    lab.model
      ..calls('read_file', {'path': '$home/secrets.json'})
      ..says('It is in $home/secrets.json, I think.', chunk: 1 << 10);
    final end = await client.restOf(await client.submit(id, 'Where?'));
    expect(end.payload['text'], isNot(contains(home)));
    final complete = await client.event('tool.complete');
    expect(jsonEncode(complete.payload), isNot(contains(home)));
    final again = await client.call('session.resume', {'session_id': id});
    expect(jsonEncode(again), isNot(contains(home)));
  });
}
