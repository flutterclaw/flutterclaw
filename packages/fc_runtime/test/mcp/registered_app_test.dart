import 'dart:io';

import 'package:fc_runtime/src/mcp/mcp.dart';
import 'package:fc_runtime/src/mcp/sign_in/mcp_code.dart';

import '../tools/support/tool_fixture.dart';
import 'fake_mcp_server.dart';
import 'fake_sign_in.dart';

void main() {
  late ToolFixture fixture;
  late FakeMcpServer server;
  late FakeSignIn service;
  late List<Duration> pauses;

  setUp(() async {
    fixture = ToolFixture.create();
    server = await FakeMcpServer.start('2025-11-25');
    service = FakeSignIn(server)
      // Nobody can introduce themselves there.
      ..metadata = {'registration_endpoint': null}
      ..resource = {
        'scopes_supported': ['all', 'of', 'it'],
      };
    pauses = [];
  });

  LocalMcp mcpFor(RegisteredApp app) {
    final mcp = LocalMcp(
      fixture.kernel,
      givenHttp: testHttp(),
      appFor: (_) => app,
      pause: (time) async => pauses.add(time),
    );
    addTearDown(mcp.stop);
    return mcp;
  }

  McpServer files() => McpServer(name: 'files', url: server.url);

  Matcher refusedAs(SignInProblem problem) => throwsA(
    isA<RuntimeRefusal>().having(SignInProblem.of, 'problem', problem),
  );

  group('where the browser comes back', () {
    /// A port that is free, and one that is not.
    Future<(int, int)> ports() async {
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final port = free.port;
      await free.close();
      return (port, taken.port);
    }

    test('the app is known already, at an address that is', () async {
      final (free, taken) = await ports();
      final mcp = mcpFor(
        RegisteredApp(
          id: 'by-hand',
          scope: 'read write',
          ports: [taken, free],
          parameters: const {'lasts': 'long'},
        ),
      );
      final started = await mcp.startSignIn(files());
      final asked = started.page.queryParameters;
      expect(asked['client_id'], 'by-hand');
      expect(asked['redirect_uri'], 'http://127.0.0.1:$free/mcp/callback');
      // Only what was chosen there, whatever else the server knows.
      expect(asked['scope'], 'read write');
      expect(asked['lasts'], 'long');
      expect(started.code, isNull);

      final done = mcp.finishSignIn(started.id);
      expect(await service.agree(started.page, app: 'by-hand'), 200);
      final saved = await done;
      expect(saved.state, McpConnectionState.ready, reason: saved.error);
      expect(service.registered, isEmpty);
      final form = service.tokenRequests.single;
      expect(form['client_id'], 'by-hand');
      expect(form, isNot(contains('client_secret')));
      expect(service.tokenLogins.single, isNull);
    });

    test('nothing more is asked for than was chosen there', () async {
      final mcp = mcpFor(const RegisteredApp(id: 'by-hand', scope: 'read'));
      final first = await mcp.startSignIn(files());
      final done = mcp.finishSignIn(first.id);
      service.tokens['scope'] = 'read extra';
      await service.agree(first.page, app: 'by-hand');
      await done;
      final again = await mcp.startSignIn(files());
      expect(again.page.queryParameters['scope'], 'read');
      mcp.cancelSignIn(again.id);
    });

    test('no port is free', () async {
      final (_, taken) = await ports();
      final mcp = mcpFor(
        RegisteredApp(id: 'by-hand', scope: 'read', ports: [taken]),
      );
      await expectLater(
        mcp.startSignIn(files()),
        refusedAs(SignInProblem.unreachable),
      );
    });
  });

  group('with a code', () {
    const app = RegisteredApp(id: 'by-hand', scope: 'repo', usesCode: true);

    setUp(() {
      service.metadata['device_authorization_endpoint'] =
          '${service.origin}/device';
    });

    test('the phone asks until the user has typed it in', () async {
      service
        ..codeAnswers = [
          {'error': 'authorization_pending'},
          {'error': 'slow_down'},
          {'error': 'authorization_pending'},
          {},
        ]
        ..tokens = {'expires_in': 3600, 'scope': 'repo,read:org'};
      final mcp = mcpFor(app);
      final started = await mcp.startSignIn(files());
      expect(started.code, 'WDJB-MJHT');
      expect(started.page, Uri.https('service.test', '/device'));
      expect(service.codeRequests.single, {
        'client_id': 'by-hand',
        'scope': 'repo',
      });
      // Nothing is asked before somebody waits for it.
      expect(service.tokenRequests, isEmpty);

      final saved = await mcp.finishSignIn(started.id);
      expect(saved.state, McpConnectionState.ready, reason: saved.error);
      expect(saved.signIn, McpSignIn.active);
      expect([for (final pause in pauses) pause.inSeconds], [5, 5, 10, 10]);
      expect(service.tokenRequests, hasLength(4));
      for (final form in service.tokenRequests) {
        expect(form['device_code'], 'device-1');
        expect(form, isNot(contains('client_secret')));
      }
      // The next sign-in asks for the same, one by one.
      final again = await mcp.startSignIn(files());
      expect(service.codeRequests.last['scope'], 'repo read:org');
      mcp.cancelSignIn(again.id);
    });

    test('the access is renewed without a secret', () async {
      service.codeAnswers = [{}];
      final mcp = mcpFor(app);
      final started = await mcp.startSignIn(files());
      await mcp.finishSignIn(started.id);
      service.expireToken();
      // The server is asked again, refuses the token and gets the next one.
      final server = await mcp.reconnect('files');
      expect(server.state, McpConnectionState.ready, reason: server.error);
      final form = service.tokenRequests.last;
      expect(form['grant_type'], 'refresh_token');
      expect(form['client_id'], 'by-hand');
      expect(form, isNot(contains('client_secret')));
    });

    test('the access ends when GitHub says so in its way', () async {
      service.codeAnswers = [{}];
      final mcp = mcpFor(app);
      final started = await mcp.startSignIn(files());
      await mcp.finishSignIn(started.id);
      service
        ..expireToken()
        ..tokenFailure = (status: 200, json: {'error': 'server_error'});
      // It may think better of it.
      expect((await mcp.reconnect('files')).signIn, McpSignIn.active);
      service.tokenFailure = (
        status: 200,
        json: {'error': 'bad_refresh_token'},
      );
      final ended = await mcp.reconnect('files');
      expect(ended.signIn, McpSignIn.ended);
      expect(ended.state, McpConnectionState.needsLogin);
    });

    test('an agent waits as long as a code is good', () {
      final tool = fixture.tools
          .toolsOf('default')
          .firstWhere((tool) => tool.descriptor.name == 'mcp_manage');
      expect(tool.descriptor.timeout, greaterThan(McpCode.longest));
    });

    test('a service that is busy is asked again, and less often', () async {
      service
        ..tokenFailure = (status: 503, json: {})
        ..codeAnswers = [{}];
      final mcp = mcpFor(app);
      final started = await mcp.startSignIn(files());
      final saved = await mcp.finishSignIn(started.id);
      expect(saved.signIn, McpSignIn.active);
      expect([for (final pause in pauses) pause.inSeconds], [5, 10]);
    });

    for (final (error, problem) in [
      ('access_denied', SignInProblem.declined),
      ('expired_token', SignInProblem.ended),
      ('device_flow_disabled', SignInProblem.refused),
    ]) {
      test('it ends when the service says $error', () async {
        service.codeAnswers = [
          {'error': error},
        ];
        final mcp = mcpFor(app);
        final started = await mcp.startSignIn(files());
        await expectLater(mcp.finishSignIn(started.id), refusedAs(problem));
        expect(mcp.servers, isEmpty);
      });
    }

    test('whoever gives up is not asked for any more', () async {
      final mcp = mcpFor(app);
      final started = await mcp.startSignIn(files());
      final done = mcp.finishSignIn(started.id);
      final refused = expectLater(done, refusedAs(SignInProblem.declined));
      mcp.cancelSignIn(started.id);
      await refused;
      expect(mcp.servers, isEmpty);
    });

    test('there is no address to paste', () async {
      final mcp = mcpFor(app);
      final started = await mcp.startSignIn(files());
      await expectLater(
        mcp.finishSignIn(
          started.id,
          redirect: Uri.parse('http://127.0.0.1/mcp/callback?code=1'),
        ),
        throwsA(isA<RuntimeRefusal>()),
      );
      mcp.cancelSignIn(started.id);
    });

    test('a service without codes says so', () async {
      service.metadata.remove('device_authorization_endpoint');
      await expectLater(
        mcpFor(app).startSignIn(files()),
        refusedAs(SignInProblem.notOffered),
      );
    });
  });

  test('a code that is none is not shown', () {
    const good = {
      'device_code': 'd',
      'user_code': 'WDJB-MJHT',
      'verification_uri': 'https://service.test/device',
    };
    expect(McpCode.read(good)?.shown, 'WDJB-MJHT');
    for (final bad in <JsonMap>[
      {...good, 'user_code': 'Call 555 0100 now'},
      {...good, 'verification_uri': 'http://service.test/device'},
      {...good, 'verification_uri': 'intent://service.test'},
      {...good, 'device_code': null},
    ]) {
      expect(McpCode.read(bad), isNull, reason: '$bad');
    }
  });

  test('a service is offered when the app is registered there', () {
    Connector? find(Map<String, String> apps, String id) =>
        connectorsWith(apps)
            .where((connector) => connector.id == id)
            .firstOrNull;

    expect(find(const {}, 'dropbox'), isNull);
    final github = find(const {'github': ' '}, 'github')!;
    expect(github.login, ConnectorLogin.key);
    expect(github.app!.id, isEmpty);

    const apps = {'dropbox': 'key-1', 'github': 'id-1'};
    final dropbox = find(apps, 'dropbox')!;
    expect(dropbox.login, ConnectorLogin.signIn);
    expect(dropbox.app!.id, 'key-1');
    final signIn = find(apps, 'github')!;
    expect(signIn.login, ConnectorLogin.signIn);
    expect(signIn.app!.id, 'id-1');
    // Who cannot sign in, such as in a company that forbids it, takes a key.
    expect(signIn.keyPage, isNotNull);
  });
}
