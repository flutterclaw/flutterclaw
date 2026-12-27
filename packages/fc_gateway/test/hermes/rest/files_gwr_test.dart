import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'rest_harness_gwr.dart';

void main() {
  late Rest rest;

  setUp(() async {
    rest = await Rest.open();
    await rest.phone.runtime.files.write(
      'default',
      'notes/todo.md',
      utf8.encode('# Tea\n'),
    );
  });

  Future<JsonMap> at(String route, String path) =>
      rest.get(route, query: {'path': path});

  test('the workspace is shown as /workspace', () async {
    expect(await rest.get('/api/fs/default-cwd'), {
      'cwd': '/workspace',
      'branch': '',
    });
    expect(await at('/api/fs/list', '/workspace/notes'), {
      'entries': [
        {
          'name': 'todo.md',
          'path': '/workspace/notes/todo.md',
          'isDirectory': false,
        },
      ],
    });
    final text = await at('/api/fs/read-text', '/workspace/notes/todo.md');
    expect(text['text'], '# Tea\n');
    expect(text['language'], 'markdown');
    expect(text['binary'], isFalse);
    final stat = await at('/api/fs/stat', '/workspace/notes/todo.md');
    expect(stat['size'], 6);
    expect(await at('/api/fs/git-root', '/workspace'), {'root': null});
    final url = await at('/api/fs/read-data-url', 'notes/todo.md');
    expect(url['dataUrl'], startsWith('data:text/markdown;base64,'));
  });

  test('a missing folder and a file give the codes of Hermes', () async {
    expect((await at('/api/fs/list', '/workspace/no'))['error'], 'ENOENT');
    expect(
      (await at('/api/fs/list', '/workspace/notes/todo.md'))['error'],
      'ENOTDIR',
    );
  });

  test('files are written, renamed, uploaded and deleted', () async {
    await rest.ok(
      'POST',
      '/api/fs/write-text',
      body: {'path': '/workspace/notes/a.txt', 'content': 'one'},
    );
    final renamed = await rest.ok(
      'POST',
      '/api/fs/rename',
      body: {'path': '/workspace/notes/a.txt', 'name': 'b.txt'},
    );
    expect(renamed['path'], '/workspace/notes/b.txt');
    await rest.ok(
      'POST',
      '/api/files/upload',
      body: {
        'path': '/workspace/up.bin',
        'data_url': 'data:application/octet-stream;base64,AAEC',
      },
    );
    final listing = await at('/api/files', '/workspace');
    expect(listing['locked_root'], '/workspace');
    expect(
      (listing['entries']! as List<Object?>).cast<JsonMap>().map(
        (entry) => entry['name'],
      ),
      ['notes', 'up.bin'],
    );
    final download = await rest.send(
      'GET',
      '/api/files/download',
      query: {'path': '/workspace/up.bin'},
    );
    expect(download.body, [0, 1, 2]);
    await rest.ok(
      'POST',
      '/api/files/mkdir',
      body: {'path': '/workspace/empty'},
    );
    await rest.ok('DELETE', '/api/files', body: {'path': '/workspace/empty'});
    final full = await rest.send(
      'DELETE',
      '/api/files',
      body: {'path': '/workspace/notes'},
    );
    expect(full.status, 409);
  });

  test('writing needs the folder to exist', () async {
    final reply = await rest.send(
      'POST',
      '/api/fs/write-text',
      body: {'path': '/workspace/new/a.txt', 'content': 'x'},
    );
    expect(reply.status, 400);
  });

  test('nothing outside the workspace can be named', () async {
    final secret = File('${rest.phone.home}/secret.txt')
      ..writeAsStringSync('secret');
    const outside = [
      '/etc/passwd',
      '/workspace/../secret.txt',
      '/workspace/notes/../../secret.txt',
      '../secret.txt',
      'notes/../../secret.txt',
      r'..\secret.txt',
      '~/../secret.txt',
      'file:///etc/passwd',
      '/workspacex/a',
      'a\u0000b',
    ];
    final paths = [...outside, secret.path];
    for (final path in paths) {
      for (final route in [
        '/api/fs/list',
        '/api/fs/read-text',
        '/api/fs/read-data-url',
        '/api/fs/stat',
        '/api/fs/download',
        '/api/fs/git-root',
        '/api/git/status',
        '/api/files',
        '/api/files/read',
        '/api/files/download',
        '/api/media',
      ]) {
        final reply = await rest.send('GET', route, query: {'path': path});
        expect(reply.status, 403, reason: '$route $path: ${Rest.text(reply)}');
      }
      for (final (method, route, body) in [
        ('POST', '/api/fs/write-text', {'path': path, 'content': 'x'}),
        ('POST', '/api/fs/rename', {'path': path, 'name': 'x'}),
        (
          'POST',
          '/api/files/upload',
          {'path': path, 'data_url': 'data:;base64,'},
        ),
        ('POST', '/api/files/mkdir', {'path': path}),
        ('DELETE', '/api/files', {'path': path}),
      ]) {
        final reply = await rest.send(method, route, body: body);
        expect(reply.status, 403, reason: '$method $route $path');
      }
    }
    for (final name in ['..', '.', 'a/b', r'a\b', '']) {
      final reply = await rest.send(
        'POST',
        '/api/fs/rename',
        body: {'path': '/workspace/notes/todo.md', 'name': name},
      );
      expect(reply.status, 400, reason: name);
    }
    expect(secret.readAsStringSync(), 'secret');
  });

  test('a link out of the workspace is not followed', () async {
    File('${rest.phone.home}/secret.txt').writeAsStringSync('secret');
    final workspace = rest.phone.runtime.agents.defaultAgent.workspace;
    Link('$workspace/out').createSync(rest.phone.home);
    for (final route in ['/api/fs/read-text', '/api/files/read']) {
      final reply = await rest.send(
        'GET',
        route,
        query: {'path': '/workspace/out/secret.txt'},
      );
      expect(reply.status, isNot(200), reason: route);
      expect(Rest.text(reply), isNot(contains(rest.phone.home)));
    }
  });

  test('malformed requests are answered', () async {
    for (final route in ['/api/fs/list', '/api/fs/read-text', '/api/media']) {
      expect((await rest.send('GET', route)).status, 422, reason: route);
    }
    final bad = await rest.send(
      'POST',
      '/api/files/upload',
      body: {'path': '/workspace/x', 'data_url': 'data:;base64,%%%'},
    );
    expect(bad.status, 400);
  });
}
