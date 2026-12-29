import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../mcp/fake_mcp_server.dart';
import 'support.dart';

const _key = 'secret-key-0001';

void main() {
  late UpdatedPhone phone;
  late ClawRuntime runtime;
  setUp(() => phone = UpdatedPhone());

  /// The server that version 1 had, and what the user is told about it.
  Future<(McpServer, List<MigrationNotice>)> update(JsonMap server) async {
    phone.legacy.config({
      'mcp_servers': [server],
    });
    final report = (await phone.migrate())!;
    runtime = await phone.open();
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

  test('also without encryption, and then the user is told', () async {
    const address = 'http://mcp.example.com/mcp?token=$_key';
    final (server, notices) = await update({
      'name': 'Search',
      'base_url': address,
    });
    expect(
      (server.isEnabled, '${server.url}'),
      (true, 'http://mcp.example.com/mcp?token=***'),
    );
    expect(phone.host.secrets.values['mcp_address_search'], address);
    expect(notices, isEmpty);
    expect(
      noticesOf(
        phone.report,
        MigrationNoticeKind.addressNotEncrypted,
      ).map((notice) => notice.values),
      [
        {'kind': 'mcp', 'name': 'search'},
      ],
    );
  });

  test('one of a hosted service works and can be changed after that', () async {
    final hosted = await FakeMcpServer.start(
      '2026-07-28',
      address: '127.0.0.2',
    );
    final asked = <String>{};
    hosted.intercept = (request, _) async {
      asked.add('${request.uri}');
      if (request.uri.queryParameters['api_key'] == _key) return false;
      request.response.statusCode = 401;
      await request.response.close();
      return true;
    };
    const place = '/@owner/server/mcp';
    String at(String rest) => 'http://127.0.0.2:${hosted.port}$place$rest';
    final (server, _) = await update({
      'name': 'Hosted',
      'base_url': at('?api_key=$_key&profile=home'),
    });
    expect('${server.url}', at('?api_key=***&profile=home'));
    final mcp = runtime.mcp;
    final ready = await mcp.reconnect('hosted');
    expect(ready.state, McpConnectionState.ready, reason: ready.error);
    expect(asked, {'$place?api_key=$_key&profile=home'});

    asked.clear();
    final off = await mcp.save(ready.copyWith(isEnabled: false));
    expect((off.isEnabled, asked.isEmpty), (false, true));
    final on = await mcp.save(
      off.copyWith(isEnabled: true, title: () => 'Search'),
    );
    expect(on.state, McpConnectionState.ready, reason: on.error);
    expect((on.title, on.url), ('Search', server.url));
    expect(asked, {'$place?api_key=$_key&profile=home'});

    asked.clear();
    final edited = await mcp.save(
      McpServer(
        name: 'hosted',
        url: Uri.parse(at('?api_key=***&profile=work')),
      ),
    );
    expect(edited.state, McpConnectionState.ready, reason: edited.error);
    expect(asked, {'$place?api_key=$_key&profile=work'});
  });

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
