import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart' show LocalNode;
import 'package:fc_runtime/fc_runtime.dart' show McpService, RegisteredApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/service_sign_in_run.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// A service with a sign-in, on this computer. It takes everybody who comes back
/// from its page.
final class _Service {
  _Service(this._server, this._wantsCode) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<_Service> start({bool wantsCode = false}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    return _Service(server, wantsCode);
  }

  final HttpServer _server;
  final bool _wantsCode;

  String get _origin => 'http://127.0.0.1:${_server.port}';

  McpServer get asServer =>
      McpServer(name: 'notes', url: Uri.parse('$_origin/mcp'), title: 'Notes');

  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    final response = request.response;
    final path = request.uri.path;
    final isIn = request.headers.value('authorization') == 'Bearer token-1';
    final json = switch (path) {
      '/mcp' when !isIn => null,
      '/mcp' when request.method == 'POST' => _tool(
        jsonDecode(body) as JsonMap,
      ),
      '/.well-known/oauth-protected-resource/mcp' => {
        'resource': '$_origin/mcp',
        'authorization_servers': [_origin],
      },
      '/.well-known/oauth-authorization-server' => {
        'issuer': _origin,
        'authorization_endpoint': '$_origin/authorize',
        'token_endpoint': '$_origin/token',
        'registration_endpoint': '$_origin/register',
        if (_wantsCode) 'device_authorization_endpoint': '$_origin/device',
        'code_challenge_methods_supported': ['S256'],
      },
      '/register' => {...jsonDecode(body) as JsonMap, 'client_id': 'app-1'},
      '/device' => {
        'device_code': 'device-1',
        'user_code': 'WDJB-MJHT',
        'verification_uri': 'https://service.test/device',
      },
      '/token' => {'access_token': 'token-1', 'token_type': 'Bearer'},
      _ => null,
    };
    if (json == null) {
      response.statusCode = path == '/mcp' && !isIn ? 401 : 404;
      if (!isIn) response.headers.set('www-authenticate', 'Bearer');
    } else {
      response
        ..statusCode = path == '/register' ? 201 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(json));
    }
    await response.close();
  }

  static JsonMap _tool(JsonMap asked) => {
    'jsonrpc': '2.0',
    'id': asked['id'],
    'result': switch (asked['method']) {
      'initialize' => {
        'protocolVersion': '2025-06-18',
        'capabilities': {'tools': <String, Object?>{}},
        'serverInfo': {'name': 'notes', 'version': '1'},
      },
      'tools/list' => {
        'tools': [
          {
            'name': 'find',
            'description': 'Finds notes',
            'inputSchema': {'type': 'object'},
          },
        ],
      },
      _ => <String, Object?>{},
    },
  };
}

/// Sign-ins that end when a test says so.
final class _SignIns implements McpService {
  final StreamController<ServiceSignIn> _asked = StreamController.broadcast();
  final Map<String, Completer<McpServer>> ends = {};
  final McpServer server = McpServer(
    name: 'notes',
    url: Uri.https('notes.example', '/mcp'),
  );

  void ask(String id) {
    ends[id] = Completer();
    _asked.add(
      ServiceSignIn(
        id: id,
        server: server,
        page: Uri.https('notes.example', '/authorize'),
        expiresAt: DateTime.utc(2027),
      ),
    );
  }

  @override
  Stream<ServiceSignIn> get signInsToShow => _asked.stream;

  @override
  Future<McpServer> finishSignIn(String id, {Uri? redirect}) =>
      ends[id]!.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What the page of the service does in the end.
Uri _back(ServiceSignIn signIn, Map<String, String> answer) {
  final asked = signIn.page.queryParameters;
  return Uri.parse(asked['redirect_uri']!)
      .replace(queryParameters: {'state': asked['state'], ...answer});
}

Future<void> _visit(Uri page) async {
  final client = HttpClient();
  final request = await client.getUrl(page);
  await (await request.close()).drain<void>();
  client.close(force: true);
}

/// Whoever built the app has registered it at [address]. The agent has an isolate
/// of its own, and with it its own list.
void Function(LocalNode node) _registerAt(String address) =>
    (_) => connectors = [
      Connector(
        'notes',
        'Notes',
        address,
        ConnectorKind.notes,
        'Notes',
        app: const RegisteredApp(id: 'by-hand', scope: 'all', usesCode: true),
      ),
    ];

void main() {
  test('a sign-in connects a service and closes the browser', () async {
    final service = await _Service.start();
    final phone = await TestPhone.start();
    final services = phone.now.services;
    final steps = <ServiceStep>[];
    await for (final step in services.signIn(service.asServer)) {
      steps.add(step);
      if (step case ServiceInBrowser(:final signIn)) {
        expect(services.all.value, isEmpty);
        unawaited(_visit(_back(signIn, {'code': 'right'})));
      }
    }
    final started = (steps.first as ServiceInBrowser).signIn;
    expect(phone.opened, [started.page]);
    expect(phone.closedBrowsers, 1);
    final done = (steps.last as ServiceSignedIn).service;
    expect(done.signIn, McpSignIn.active);
    expect((done.state, done.toolCount), (McpConnectionState.ready, 1));
    expect(services.all.value.single.signIn, McpSignIn.active);

    final out = await services.removeCredential('notes');
    expect(out.signIn, McpSignIn.none);
    expect(out.state, McpConnectionState.needsLogin);
  });

  test('says why a sign-in did not work', () async {
    final service = await _Service.start();
    final phone = await TestPhone.start();
    final errors = <Trouble>[];
    await for (final step
        in phone.now.services
            .signIn(service.asServer)
            .handleError((Object error) => errors.add(error as Trouble))) {
      final ServiceInBrowser(:signIn) = step as ServiceInBrowser;
      unawaited(_visit(_back(signIn, {'error': 'access_denied'})));
    }
    expect(errors.single.reason, SignInProblem.declined.name);
    expect(phone.now.services.all.value, isEmpty);
    expect(phone.closedBrowsers, 1);
  });

  test('goes on with the address where the browser ended', () async {
    final service = await _Service.start();
    final phone = await TestPhone.start();
    final services = phone.now.services;
    final started = Completer<ServiceSignIn>();
    final done = Completer<McpServer>();
    services
        .signIn(service.asServer)
        .listen(
          (step) => switch (step) {
            ServiceInBrowser(:final signIn) => started.complete(signIn),
            ServiceSignedIn(:final service) => done.complete(service),
          },
        );
    final signIn = await started.future;
    await expectLater(
      services.endedAt(signIn.id, Uri.parse('http://localhost/?code=other')),
      throwsTrouble(TroubleKind.rejected),
    );
    await services.endedAt(signIn.id, _back(signIn, {'code': 'right'}));
    expect((await done.future).signIn, McpSignIn.active);
  });

  test('a page with a code is left to the user', () async {
    final service = await _Service.start(wantsCode: true);
    final phone = await TestPhone.start();
    await phone.now.there(_registerAt('${service.asServer.url}'));
    final services = phone.now.services;
    final shown = Completer<ServiceSignIn>();
    final run = services.signIn(service.asServer).listen((step) {
      if (step case ServiceInBrowser(:final signIn)) shown.complete(signIn);
    });
    final signIn = await shown.future;
    expect(signIn.code, 'WDJB-MJHT');
    expect(phone.opened, isEmpty);
    await services.openPage(signIn);
    expect(phone.opened, [Uri.https('service.test', '/device')]);
    await run.cancel();
  });

  test('two that agents ask for come one after the other', () async {
    final mcp = _SignIns();
    final seen = <String?>[];
    final subscription = signInsInTurn(mcp)
        .listen((signIn) => seen.add(signIn?.id));
    addTearDown(subscription.cancel);
    ['a', 'b', 'c', 'd'].forEach(mcp.ask);
    await pumpEventQueue();
    expect(seen, [null, 'a']);
    // One that has run out while it waited is never shown.
    mcp.ends['b']!.completeError(SignInProblem.ended.refusal('Too late.'));
    await pumpEventQueue();
    expect(seen, [null, 'a']);
    mcp.ends['a']!.complete(mcp.server);
    await pumpEventQueue();
    expect(seen.skip(2), ['c']);
    // Whatever goes wrong, the page does not stay.
    mcp.ends['c']!.completeError(const FileSystemException('full'));
    mcp.ends['d']!.completeError(StateError('odd'));
    await pumpEventQueue();
    expect(seen.skip(3), ['d', null]);
  });

  test('whoever stops listening gives up', () async {
    final service = await _Service.start();
    final phone = await TestPhone.start();
    final services = phone.now.services;
    final started = Completer<ServiceSignIn>();
    final run = services.signIn(service.asServer).listen((step) {
      started.complete((step as ServiceInBrowser).signIn);
    });
    final signIn = await started.future;
    await run.cancel();
    expect(phone.closedBrowsers, 1);
    await expectLater(
      services.endedAt(signIn.id, _back(signIn, {'code': 'right'})),
      throwsA(
        isA<Trouble>().having(
          (trouble) => trouble.reason,
          'reason',
          SignInProblem.ended.name,
        ),
      ),
    );
    expect(services.all.value, isEmpty);
  });
}
