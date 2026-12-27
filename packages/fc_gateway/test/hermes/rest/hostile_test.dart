import 'dart:convert';

import 'package:test/test.dart';

import 'rest_routes.dart';

/// What a client may put where a name, an id or a path belongs.
const List<String> _names = [
  'nope',
  '..',
  '%2e%2e',
  r'a\..\b',
  'a b',
  "'; --",
  '\u0000',
];

const List<Map<String, String>> _queries = [
  {},
  {'profile': '../x'},
  {'profile': 'nobody'},
  {'path': '../../etc/passwd'},
  {'path': '/etc/passwd'},
  {'path': '/workspace/../..'},
  {'path': 'file:///etc/passwd', 'cwd': '..'},
  {'name': '..', 'q': '\u0000', 'days': '-1', 'limit': 'x'},
  {'request_id': 'r', 'expected_revision': 'x'},
  {'limit': '99999999999999999999', 'offset': '1e9', 'refresh': 'maybe'},
];

const List<String> _bodies = [
  '',
  'not json',
  '[]',
  '"text"',
  '{}',
  '{"name": 5, "path": [], "content": {}, "enabled": "x", "updates": 1}',
  '{"name": "..", "path": "../../x", "content": "c", "data_url": "data:,x", '
      '"new_path": "/etc/x", "new_name": "..", "profile": "../x"}',
  '{"provider": 1, "model": null, "scope": [], "servers": {"a": 1}, '
      '"schedule": "x", "prompt": "p", "request_id": 7, "config": []}',
];

/// Writes every signed-in client may ask for: they act on the conversations and
/// on the files of the workspace, which the client can also ask the agent for.
/// The files for a chat go nowhere but into a message of the client.
const List<String> _openToAll = [
  'POST /api/fs/write-text',
  'POST /api/fs/rename',
  'POST /api/files/upload',
  'POST /api/files/mkdir',
  'DELETE /api/files',
  'POST /api/chat/image-upload',
  'POST /api/chat/media-upload',
  'POST /api/chat/file-upload',
  'POST /api/sessions/owner-backfill',
  'PATCH /api/sessions/{id}',
  'DELETE /api/sessions/{id}',
];

void main() {
  test('no request to any route ends in a server error', () async {
    final rest = await Rest.open();
    final routes = rest.routes;
    expect(routes, hasLength(greaterThan(60)));
    var sent = 0;
    for (final route in routes) {
      final [method, pattern] = route.split(' ');
      final writes = method != 'GET';
      for (final (index, name) in _names.indexed) {
        final path = pattern.replaceAll(RegExp(r'\{[^}]*\}'), name);
        // The names only matter to routes that take one.
        if (index > 0 && path == pattern) break;
        for (final query in _queries) {
          for (final body in writes ? _bodies : const ['']) {
            final reply = await rest.send(
              method,
              path,
              query: query,
              bytes: utf8.encode(body),
              headers: {'content-type': 'application/json'},
            );
            sent++;
            final text = Rest.text(reply);
            final reason = '$method $path $query $body -> $text';
            expect(reply.status, lessThan(500), reason: reason);
            expect(text, isNot(contains(rest.phone.home)), reason: reason);
            expect(text, isNot(contains('root:')), reason: reason);
          }
        }
      }
    }
    expect(sent, greaterThan(1000));
  });

  test('a client that may only talk changes nothing', () async {
    final rest = await Rest.open();
    rest.caller = Rest.guest;
    final open = <String>[];
    for (final route in rest.routes) {
      final [method, pattern] = route.split(' ');
      if (method == 'GET') continue;
      final reply = await rest.send(
        method,
        pattern.replaceAll(RegExp(r'\{[^}]*\}'), 'x'),
        body: const <String, Object?>{},
      );
      if (reply.status != 403) open.add(route);
    }
    expect(open, _openToAll);
  });
}
