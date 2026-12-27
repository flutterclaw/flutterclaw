import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../api/api_harness.dart';

void main() {
  late Api api;
  late FakeHost host;

  setUp(() async {
    // Whatever toolsets the platform has: they are its own choice.
    HostTool tool(String name, String toolset, ToolRisk risk) => HostTool(
      descriptor: ToolDescriptor(
        name: name,
        description: 'Test tool $name.',
        parameters: const {'type': 'object', 'properties': <String, Object?>{}},
        toolset: toolset,
        risk: risk,
      ),
    );
    host = FakeHost(
      tools: [
        tool('contacts_search', 'people', ToolRisk.readPrivate),
        tool('battery_status', 'gadgets', ToolRisk.read),
      ],
    );
    host.tools.handler = (_) async => const ToolResult(text: '80 percent');
    api = await Api.start(host: host);
    api.phone.runtime.tools.register(FakeTool('other', toolset: 'gadgets'));
  });

  Iterable<String> ran(String name) => [
    for (final call in host.tools.calls)
      if (call.name == name) name,
  ];

  const meta = {
    'io.modelcontextprotocol/protocolVersion': '2026-07-28',
    'io.modelcontextprotocol/clientInfo': {'name': 't', 'version': '1'},
    'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
  };

  Future<Reply> send(
    JsonMap message, {
    String? key,
    Map<String, String> headers = const {},
  }) => api.send('POST', '/mcp', body: message, key: key, headers: headers);

  JsonMap request(String method, [JsonMap params = const {}, Object id = 1]) =>
      {'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params};

  Future<Reply> modern(
    String method, {
    JsonMap params = const {},
    String? key,
    Map<String, String> headers = const {},
  }) => send(
    request(method, {...params, '_meta': meta}),
    key: key,
    headers: {
      'mcp-protocol-version': '2026-07-28',
      'mcp-method': method,
      if (method == 'tools/call') 'mcp-name': params.str('name')!,
      ...headers,
    },
  );

  test('an older client begins with initialize', () async {
    final reply = await send(
      request('initialize', {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'c', 'version': '1'},
      }),
    );
    final result = reply.json.object('result')!;
    expect(result.str('protocolVersion'), '2025-06-18');
    expect(result.object('serverInfo')!.str('name'), 'FlutterClaw');
    expect(result.object('capabilities')!.keys, ['tools']);
    expect(reply.headers, isNot(contains('mcp-session-id')));
    expect(result.keys, isNot(contains('resultType')));

    final noted = await send({
      'jsonrpc': '2.0',
      'method': 'notifications/initialized',
    });
    expect((noted.status, noted.text), (202, ''));

    final unknown = await send(
      request('initialize', {'protocolVersion': '1999-01-01'}),
    );
    expect(unknown.json.object('result')!.str('protocolVersion'), '2025-11-25');
    final ping = await send(request('ping'));
    expect(ping.json.object('result'), isEmpty);
  });

  test('lists only the tools of the phone', () async {
    final reply = await send(request('tools/list'));
    final tools = reply.json.object('result')!.objects('tools');
    expect(tools.map((t) => t.str('name')), [
      'battery_status',
      'contacts_search',
    ]);
    expect(tools.first.object('inputSchema')!.str('type'), 'object');
    expect(tools.first.object('annotations')!.flag('readOnlyHint'), isTrue);
  });

  test('a tool runs and returns its text', () async {
    final reply = await send(request('tools/call', {'name': 'battery_status'}));
    expect(reply.json.object('result'), {
      'content': [
        {'type': 'text', 'text': '80 percent'},
      ],
      'isError': false,
    });
    expect(ran('battery_status'), hasLength(1));
  });

  test('a call can be answered as an event stream', () async {
    final stream = await api.stream(
      'POST',
      '/mcp',
      headers: {'accept': 'application/json, text/event-stream'},
      body: request('tools/call', {'name': 'battery_status'}),
    );
    await stream.done;
    expect(stream.headers['content-type'], 'text/event-stream');
    expect(stream.frames.single.event, 'message');
    expect(stream.events.single.integer('id'), 1);
  });

  test('the version without sessions discovers and calls', () async {
    final found = await modern('server/discover');
    final result = found.json.object('result')!;
    expect(result.str('resultType'), 'complete');
    expect(result.strings('supportedVersions'), [
      '2026-07-28',
      '2025-11-25',
      '2025-06-18',
      '2025-03-26',
    ]);
    final list = await modern('tools/list');
    expect(list.json.object('result')!.str('cacheScope'), 'private');
    final call = await modern('tools/call', params: {'name': 'battery_status'});
    expect(call.json.object('result')!.flag('isError'), isFalse);
    final gone = await modern('initialize');
    expect(gone.status, 404);
    expect(gone.json.object('error')!.integer('code'), -32601);
  });

  test('refuses versions and headers that do not add up', () async {
    Future<(int, int?)> of(Future<Reply> reply) async {
      final got = await reply;
      return (got.status, got.json.object('error')?.integer('code'));
    }

    expect(
      await of(
        send(
          request('server/discover'),
          headers: {'mcp-protocol-version': '2030-01-01'},
        ),
      ),
      (400, -32022),
    );
    expect(
      await of(
        send(
          request('tools/list'),
          headers: {'mcp-protocol-version': '2030-01-01'},
        ),
      ),
      (400, -32022),
    );
    expect(await of(modern('tools/list', headers: {'mcp-method': 'ping'})), (
      400,
      -32020,
    ));
    expect(
      await of(
        modern(
          'tools/call',
          params: {'name': 'battery_status'},
          headers: {'mcp-name': 'contacts_search'},
        ),
      ),
      (400, -32020),
    );
    expect(ran('battery_status'), isEmpty);
  });

  test('a peer is offered and allowed only what is harmless', () async {
    final list = await send(request('tools/list'), key: api.peerKey);
    expect(
      list.json.object('result')!.objects('tools').map((t) => t.str('name')),
      ['battery_status'],
    );
    final call = await send(
      request('tools/call', {'name': 'contacts_search'}),
      key: api.peerKey,
    );
    expect(call.json.object('error')!.integer('code'), -32602);
    expect(ran('contacts_search'), isEmpty);
  });

  test('a private tool waits for the owner', () async {
    final pending = send(request('tools/call', {'name': 'contacts_search'}));
    await api.phone.until(
      () => api.phone.runtime.interactions.open().isNotEmpty,
    );
    expect(ran('contacts_search'), isEmpty);
    final prompt = api.phone.runtime.interactions.open().single;
    await api.phone.runtime.interactions.approve(
      prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    final reply = await pending;
    expect(reply.json.object('result')!.flag('isError'), isFalse);
    expect(ran('contacts_search'), hasLength(1));
  });

  test('a cancelled call ends without running', () async {
    final pending = send(
      request('tools/call', {'name': 'contacts_search'}, 'abc'),
    );
    await api.phone.until(
      () => api.phone.runtime.interactions.open().isNotEmpty,
    );
    final noted = await send({
      'jsonrpc': '2.0',
      'method': 'notifications/cancelled',
      'params': {'requestId': 'abc'},
    });
    expect(noted.status, 202);
    final reply = await pending;
    expect(
      reply.json.object('error') ?? reply.json.object('result'),
      isNotNull,
    );
    expect(ran('contacts_search'), isEmpty);
    await api.phone.until(() => api.phone.runtime.interactions.open().isEmpty);
  });

  test('a picture comes with the result', () async {
    final runtime = api.phone.runtime;
    final picture = await runtime.media.import(
      Stream.value([137, 80, 78, 71]),
      name: 'p.png',
      mimeType: 'image/png',
    );
    host.tools.handler = (_) async => ToolResult(
      text: 'Saved to ${runtime.agents.defaultAgent.workspace}/p.png',
      media: [MediaPart(mimeType: 'image/png', blob: picture.blob)],
    );
    final reply = await send(request('tools/call', {'name': 'battery_status'}));
    final content = reply.json.object('result')!.objects('content');
    // No path of the phone goes out.
    expect(content.first.str('text'), 'Saved to p.png');
    expect(content.last, {
      'type': 'image',
      'data': base64Encode([137, 80, 78, 71]),
      'mimeType': 'image/png',
    });
  });

  test('refuses requests that are wrong', () async {
    Future<(int, int?)> post(Object body) async {
      final reply = await api.send('POST', '/mcp', body: body);
      return (reply.status, reply.json.object('error')?.integer('code'));
    }

    expect(await post('{'), (400, -32700));
    expect(await post('[{"jsonrpc":"2.0"}]'), (400, -32600));
    expect(await post({'id': 1, 'method': 'ping'}), (400, -32600));
    expect(
      await post({'jsonrpc': '2.0', 'id': <Object?>[], 'method': 'ping'}),
      (400, -32600),
    );
    expect(await post(request('resources/list')), (200, -32601));
    expect(await post(request('tools/call', {'name': 'read_file'})), (
      200,
      -32602,
    ));
    expect(
      await post(
        request('tools/call', {'name': 'battery_status', 'arguments': 'x'}),
      ),
      (200, -32602),
    );
    expect(
      (await api.send('POST', '/mcp', body: request('ping'), key: '')).status,
      401,
    );
    expect((await api.get('/mcp')).status, 405);
    expect((await api.send('DELETE', '/mcp')).status, 405);
    expect(ran('battery_status'), isEmpty);
  });

  test('the client of this app can use it', () async {
    final other = await TestRuntime.open(tearDown: addTearDown);
    final server = await other.runtime.mcp.save(
      McpServer(
        name: 'phone',
        url: Uri.parse('http://127.0.0.1:${api.port}/mcp'),
      ),
      credential: api.ownerKey,
    );
    expect(server.error, isNull);
    expect(server.toolCount, 2);
    other.model
      ..calls('tool_call', {
        'name': 'mcp_phone_battery_status',
        'arguments': <String, Object?>{},
      })
      ..says('ok');
    final session = await other.runtime.sessions.create(
      const NewSession(requestId: 'r1'),
      by: Principal.owner,
    );
    final admission = await other.runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 's1',
        text: 'battery?',
      ),
      by: Principal.owner,
    );
    await other.until(
      () =>
          other.runtime.prompts.find(admission.id)!.status ==
          AdmissionStatus.terminal,
    );
    expect(ran('battery_status'), hasLength(1));
  });
}
