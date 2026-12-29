import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support.dart';

const _key = 'secret-key-0001';

void main() {
  late UpdatedPhone phone;
  setUp(() => phone = UpdatedPhone());

  /// The server that version 1 had, and what the user is told about it.
  Future<(McpServer, List<MigrationNotice>)> update(JsonMap server) async {
    phone.legacy.config({
      'mcp_servers': [server],
    });
    final report = (await phone.migrate())!;
    final runtime = await phone.open();
    expect('${runtime.config.snapshot.values}', isNot(contains(_key)));
    return (
      runtime.mcp.servers.single,
      [
        for (final notice in report.notices)
          if (notice.values.containsKey('server')) notice,
      ],
    );
  }

  for (final (address, shown) in [
    (
      'https://mcp.example.com/mcp?exaApiKey=$_key',
      'https://mcp.example.com/mcp?exaApiKey=***',
    ),
    (
      'https://mcp.example.com/mcp/sk-ak-$_key/sse',
      'https://mcp.example.com/mcp/***/sse',
    ),
  ]) {
    test('a service with a key in its address goes on: $shown', () async {
      final (server, notices) = await update({
        'name': 'Search',
        'transport_type': 'http',
        'base_url': address,
      });
      expect((server.isEnabled, '${server.url}'), (true, shown));
      expect(phone.host.secrets.values, containsValue(address));
      expect(notices, isEmpty);
    });
  }

  test('headers that every request has turn nothing off', () async {
    final (server, notices) = await update({
      'name': 'Notes',
      'base_url': 'https://mcp.example.com/mcp',
      'headers': {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        'Connection': 'keep-alive',
        'X-Key': _key,
      },
    });
    expect(server.isEnabled, isTrue);
    expect(server.headers, {'x-key'});
    expect(notices, isEmpty);
  });

  test('a name and a password in the address go on as a header', () async {
    final (server, notices) = await update({
      'name': 'Home',
      'base_url': 'https://ana:$_key@mcp.example.com/mcp',
    });
    expect(
      (server.isEnabled, '${server.url}'),
      (true, 'https://mcp.example.com/mcp'),
    );
    expect(jsonDecode(phone.host.secrets.values['mcp_headers_home']!), {
      'authorization': 'Basic ${base64Encode(utf8.encode('ana:$_key'))}',
    });
    expect(notices, isEmpty);
  });
}
