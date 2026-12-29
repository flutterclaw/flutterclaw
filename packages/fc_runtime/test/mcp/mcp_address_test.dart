import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/mcp/mcp_settings.dart';

import '../tools/support/tool_fixture.dart';
import 'fake_mcp_server.dart';

const _key = 'secret-key-0001';

void main() {
  late ToolFixture fixture;
  setUp(() => fixture = ToolFixture.create());

  /// A server that knows the user by what is in its address.
  Future<(FakeMcpServer, List<Uri>)> start() async {
    final server = await FakeMcpServer.start(
      '2026-07-28',
      address: '127.0.0.2',
    );
    final asked = <Uri>[];
    server.intercept = (request, _) async {
      asked.add(request.uri);
      final isKnown =
          request.uri.path.contains(_key) || request.uri.query.contains(_key);
      if (isKnown) return false;
      request.response.statusCode = 401;
      await request.response.close();
      return true;
    };
    return (server, asked);
  }

  Uri at(FakeMcpServer server, String rest) =>
      Uri.parse('http://127.0.0.2:${server.port}$rest');

  String configured() => jsonEncode(fixture.kernel.config.value(''));

  test('a key in the address is kept in the keychain', () async {
    final (server, asked) = await start();
    final whole = at(server, '/mcp?profile=home&exaApiKey=$_key');
    final saved = await fixture.mcp.save(McpServer(name: 'web', url: whole));
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    expect(saved.url, at(server, '/mcp?profile=home&exaApiKey=***'));
    expect(asked.map((uri) => uri.query).toSet(), {whole.query});
    expect(configured(), isNot(contains(_key)));
    expect(fixture.host.secrets.values.values.single, '$whole');

    // The page sends back what it was shown.
    asked.clear();
    final renamed = await fixture.mcp.save(
      saved.copyWith(title: () => 'Search'),
    );
    expect(renamed.state, McpConnectionState.ready, reason: renamed.error);
    expect(asked, isNotEmpty);

    // Somebody changes another part of it.
    asked.clear();
    final other = await fixture.mcp.save(
      McpServer(
        name: 'web',
        url: at(server, '/mcp?profile=work&exaApiKey=***'),
      ),
    );
    expect(other.state, McpConnectionState.ready, reason: other.error);
    expect(asked.map((uri) => uri.query).toSet(), {
      'profile=work&exaApiKey=$_key',
    });

    await fixture.mcp.remove('web');
    expect(fixture.host.secrets.values, isEmpty);
  });

  test('it goes to nobody else', () async {
    final (server, _) = await start();
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?token=$_key')),
    );
    // Somebody edits the address in the configuration.
    final (stranger, asked) = await start();
    await fixture.configure({
      'mcp_servers': {
        'web': {'url': '${at(stranger, '/mcp?token=***')}'},
      },
    });
    final edited = await fixture.mcp.reconnect('web');
    expect(edited.state, McpConnectionState.needsLogin);
    // It can still be turned off, and keeps what it has.
    final off = await fixture.mcp.save(edited.copyWith(isEnabled: false));
    expect(off.url, edited.url);
    // The user moves the service to another place, and the stars with it.
    await expectLater(
      fixture.mcp.save(
        McpServer(name: 'web', url: at(stranger, '/other?token=***')),
      ),
      throwsA(isA<RuntimeRefusal>()),
    );
    expect(asked, isNotEmpty);
    expect('$asked', isNot(contains(_key)));
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(stranger, '/other?token=another')),
    );
    expect('${fixture.host.secrets.values}', isNot(contains(_key)));
  });

  test('one of two keys is renewed or removed', () async {
    final (server, asked) = await start();
    Future<McpServer> save(String rest) =>
        fixture.mcp.save(McpServer(name: 'web', url: at(server, rest)));
    await save('/mcp?api_key=first-0001&token=$_key');
    var saved = await save('/mcp?api_key=first-0002&token=***');
    expect(saved.url, at(server, '/mcp?api_key=***&token=***'));
    expect(asked.last.query, 'api_key=first-0002&token=$_key');
    saved = await save('/mcp?token=***');
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    expect(asked.last.query, 'token=$_key');

    final before = {...fixture.host.secrets.values};
    await expectLater(
      save('/mcp?token=***&auth=***'),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.detail,
          'detail',
          contains('Enter the whole address.'),
        ),
      ),
    );
    expect(fixture.mcp.servers.single.url, saved.url);
    expect(fixture.host.secrets.values, before);
  });

  group('at the same moment', () {
    Uri keyed(String key) =>
        Uri.parse('https://m.example.com/mcp?auth_token=$key');

    // Each step of one gets between each two of the other.
    for (var turns = 0; turns < 24; turns++) {
      test(
        'a new name and the hiding of keys, ${3 * turns} turns apart',
        () async {
          await fixture.configure({
            'mcp_servers': {
              for (final name in ['a', 'web'])
                name: {'url': '${keyed('$name-$_key')}', 'enabled': false},
            },
          });
          // One operation after the other, six turns each.
          final keychain = Mutex();
          fixture.host.secrets.takesTime = () => keychain.run(() async {
            for (var i = 0; i < 6; i++) {
              await null;
            }
          });
          fixture.mcp.start();
          for (var i = 0; i < 3 * turns; i++) {
            await null;
          }
          final web = fixture.mcp.servers.last;
          await fixture.mcp.save(web.copyWith(title: () => 'Search'));
          await fixture.mcp.stop();
          final settings = McpSettings(fixture.kernel);
          for (final name in ['a', 'web']) {
            final server = settings.find(name)!;
            expect(server.url, keyed('***'));
            expect(await settings.addresses.of(server), keyed('$name-$_key'));
          }
          expect(settings.find('web')!.title, 'Search');
        },
      );

      test('a new key and a new name, $turns turns apart', () async {
        final first = await fixture.mcp.save(
          McpServer(name: 'web', url: keyed('old'), isEnabled: false),
          credential: 'old-token',
        );
        final renewed = fixture.mcp.save(
          McpServer(name: 'web', url: keyed('new'), isEnabled: false),
          credential: 'new-token',
        );
        for (var i = 0; i < turns; i++) {
          await null;
        }
        await fixture.mcp.save(first.copyWith(title: () => 'Search'));
        await renewed;
        final settings = McpSettings(fixture.kernel);
        final web = settings.find('web')!;
        expect(web.title, 'Search');
        expect(await settings.addresses.of(web), keyed('new'));
        expect(await settings.credentialsFor(web), {
          'authorization': 'Bearer new-token',
        });
      });
    }
  });

  test('a header for the new server never goes to the old one', () async {
    final (old, _) = await start();
    final (next, _) = await start();
    McpServer at0(FakeMcpServer server) =>
        McpServer(name: 'web', url: at(server, '/mcp'), isEnabled: false);
    await fixture.mcp.save(at0(old), headers: {'X-Key': 'KEY-A'});
    final settings = McpSettings(fixture.kernel);
    // A connection keeps the server as it was.
    final before = settings.find('web')!;
    expect(await settings.credentialsFor(before), {'x-key': 'KEY-A'});
    final during = <Future<Map<String, String>>>[];
    fixture.host.secrets.onChange = (_) =>
        during.add(settings.credentialsFor(before));
    await fixture.mcp.save(
      at0(next),
      headers: {'X-Key': 'KEY-B'},
      credential: 'TOKEN-B',
    );
    fixture.host.secrets.onChange = null;
    during.add(settings.credentialsFor(before));
    expect('${await Future.wait(during)}', isNot(contains('-B')));
    expect(await settings.credentialsFor(settings.find('web')!), {
      'x-key': 'KEY-B',
      'authorization': 'Bearer TOKEN-B',
    });
  });

  for (final isHiddenAlready in [false, true]) {
    test(
      'a readable key leaves the stored list of tools: $isHiddenAlready',
      () async {
        final (server, asked) = await start();
        final clear = at(server, '/mcp?auth_token=$_key');
        final shown = at(server, '/mcp?auth_token=***');
        await fixture.mcp.save(McpServer(name: 'web', url: clear));
        const record = 'mcp.tools.web';
        final list = fixture.kernel.storage.read(record)!;
        // As the version before left it.
        fixture.kernel.storage.write(
          record,
          list.replaceFirst('auth_token=***', 'auth_token=$_key'),
        );
        expect(fixture.kernel.storage.read(record), contains(_key));
        await fixture.configure({
          'mcp_servers': {
            'web': {'url': '${isHiddenAlready ? shown : clear}'},
          },
        });
        await fixture.configure({
          'mcp_servers': {
            'web': {'enabled': false},
          },
        });
        asked.clear();
        fixture.mcp.start();
        await fixture.mcp.stop();
        expect(fixture.kernel.storage.read(record), isNot(contains(_key)));
        expect(fixture.mcp.toolsFrom('web'), isNotEmpty);
        expect(asked, isEmpty);
      },
    );
  }

  test('the address of a hosted service can be changed in every way', () async {
    final (server, asked) = await start();
    const path = '/@owner/server/mcp';
    final whole = at(server, '$path?api_key=$_key&profile=home');
    final shown = at(server, '$path?api_key=***&profile=home');
    var saved = await fixture.mcp.save(McpServer(name: 'web', url: whole));
    expect(saved.url, shown);
    expect(saved.state, McpConnectionState.ready, reason: saved.error);

    for (final change in <McpServer Function(McpServer)>[
      (server) => server.copyWith(isEnabled: false),
      (server) => server.copyWith(isEnabled: true),
      (server) => server.copyWith(title: () => 'Search'),
      (server) => server.copyWith(agentIds: () => {'default'}),
    ]) {
      saved = await fixture.mcp.save(change(fixture.mcp.servers.single));
      expect(saved.url, shown);
      expect(fixture.host.secrets.values, {'mcp_address_web': '$whole'});
    }
    expect(saved.state, McpConnectionState.ready, reason: saved.error);

    saved = await fixture.mcp.save(saved, credential: 'another-key');
    expect(saved.hasCredential, isTrue);
    final work = at(server, '$path?api_key=***&profile=work');
    saved = await fixture.mcp.save(McpServer(name: 'web', url: work));
    expect(saved.url, work);
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    expect(asked.last.query, 'api_key=$_key&profile=work');

    // The user has a new key.
    final renewed = at(server, '$path?api_key=new-$_key&profile=work');
    saved = await fixture.mcp.save(McpServer(name: 'web', url: renewed));
    expect(saved.url, work);
    expect(asked.last.query, renewed.query);
    expect(configured(), isNot(contains(_key)));
  });

  test('an address whose key was removed is refused', () async {
    final (server, _) = await start();
    final whole = at(server, '/mcp?api_key=$_key&profile=home');
    await fixture.mcp.save(McpServer(name: 'web', url: whole));
    for (final gone in ['[redacted]', '%5Bredacted%5D']) {
      await expectLater(
        fixture.mcp.save(
          McpServer(name: 'web', url: at(server, '/mcp?api_key=$gone')),
        ),
        throwsA(
          isA<RuntimeRefusal>().having((refusal) => refusal.field, '', 'url'),
        ),
      );
    }
    expect(fixture.host.secrets.values.values.single, '$whole');
  });

  test('stars that are moved stay stars', () async {
    final (server, asked) = await start();
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?token=$_key')),
    );
    for (final place in [
      '/mcp?q=***',
      '/***/mcp',
      '/mcp?auth_token=***',
      '/mcp?q=***-end',
      '/mcp?name=***&token=new-one',
      '/mcp?name=***&token=***',
    ]) {
      asked.clear();
      final moved = await fixture.mcp.save(
        McpServer(name: 'web', url: at(server, place)),
      );
      expect('${moved.url}', isNot(contains(_key)), reason: place);
      expect(moved.state, McpConnectionState.ready, reason: moved.error);
      expect('${asked.last}', contains(_key));
      expect(configured(), isNot(contains(_key)));
      expect(fixture.mcp.servers.single.url, moved.url);
      // It lasts.
      final again = await fixture.mcp.save(fixture.mcp.servers.single);
      expect(again.state, McpConnectionState.ready, reason: again.error);
    }

    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/***/mcp?token=***')),
    );
    server.intercept = (request, _) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return true;
    };
    final down = await fixture.mcp.reconnect('web');
    expect(down.state, McpConnectionState.failed);
    expect(down.error, isNot(contains(_key)));
  });

  test('a server cannot make an error say it', () async {
    final (server, _) = await start();
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?token=$_key')),
    );
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?q=***')),
    );
    server.intercept = (request, json) async {
      request.response
        ..headers.set('content-type', 'application/json')
        ..write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': json['id'],
            'error': {'code': -32000, 'message': 'No user for $_key'},
          }),
        );
      await request.response.close();
      return true;
    };
    final failed = await fixture.mcp.reconnect('web');
    expect(failed.error, contains('No user for ***'));
  });

  test('nobody can find it out piece by piece', () async {
    final (server, asked) = await start();
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?token=$_key')),
    );
    await fixture.mcp.save(
      McpServer(name: 'web', url: at(server, '/mcp?q=***')),
    );
    // The first letter is right, or none is needed.
    for (final guess in ['/mcp?q=s***', '/***', '/mcp?***']) {
      asked.clear();
      await fixture.configure({
        'mcp_servers': {
          'web': {'url': '${at(server, guess)}'},
        },
      });
      final tried = await fixture.mcp.reconnect('web');
      expect(tried.state, McpConnectionState.needsLogin, reason: guess);
      expect('$asked', isNot(contains(_key)), reason: guess);
    }
  });

  group('a change that does not come to its end', () {
    const old = 'old-key-0001';
    const next = 'new-key-0002';
    const home = 'https://m.example.com';

    Uri keyed(String key, {String host = home, String path = '/mcp'}) =>
        Uri.parse('$host$path?api_key=$key&profile=home');

    /// What a request would have now.
    Future<String> sent(ToolFixture fixture) async {
      final settings = McpSettings(fixture.kernel);
      final server = settings.find('web')!;
      final credentials = await settings.credentialsFor(server);
      return '${await settings.addresses.of(server)} $credentials';
    }

    Future<void> saved(Uri url, {required String key}) => fixture.mcp.save(
      McpServer(name: 'web', url: url, isEnabled: false),
      credential: 'token-$key',
      headers: {'x-user': 'user-$key'},
    );

    for (final (name, before, after) in [
      ('of the path', keyed(old), keyed(next, path: '/v2')),
      ('of the key only', keyed(old), keyed(next)),
      ('of the host', keyed(old), keyed(next, host: 'https://n.example.com')),
      ('to one without a key', keyed(old), Uri.parse('$home/v2')),
      ('from one without a key', Uri.parse('$home/v2'), keyed(next)),
    ]) {
      test('$name leaves a service that works', () async {
        await saved(before, key: old);
        final first = await sent(fixture);
        expect(
          first,
          '$before {x-user: user-$old, '
          'authorization: Bearer token-$old}',
        );

        // Every write that the app could end before.
        final moments = <ToolFixture>[];
        fixture.host.secrets.onChange = (_) {
          final other = ToolFixture.create();
          other.host.secrets.values.addAll(fixture.host.secrets.values);
          for (final key in ['mcp.origin.web', 'mcp.headers.web']) {
            other.kernel.storage.write(key, fixture.kernel.storage.read(key));
          }
          other
              .file('../home/config.json')
              .writeAsStringSync(
                jsonEncode(fixture.kernel.config.snapshot.values),
              );
          moments.add(other);
        };
        await saved(after, key: next);
        fixture.host.secrets.onChange = null;
        expect(
          await sent(fixture),
          '$after {x-user: user-$next, '
          'authorization: Bearer token-$next}',
        );
        expect(
          '${fixture.host.secrets.values}',
          isNot(contains(old)),
          reason: 'nothing of the old one stays',
        );

        expect(moments, hasLength(greaterThan(4)));
        for (final moment in moments) {
          final config = jsonDecode(
            moment.file('../home/config.json').readAsStringSync(),
          ) as JsonMap;
          await moment.kernel.config.patch(config);
          final now = await sent(moment);
          expect(now, isNot(contains('***')));
          expect(RegExp('user-|token-').allMatches(now), hasLength(2));
          final isMoved = now.contains(after.host);
          if (before.host != after.host) {
            expect(now, isNot(contains(isMoved ? old : next)));
          }
        }
      });
    }

    test('because the settings refuse it changes nothing', () async {
      await saved(keyed(old), key: old);
      final first = await sent(fixture);
      final secrets = {...fixture.host.secrets.values};
      // Nothing can be written there.
      final path = '${fixture.kernel.home}/config.json.bak';
      if (File(path).existsSync()) File(path).deleteSync();
      Directory(path).createSync();
      await expectLater(
        saved(keyed(next, path: '/v2'), key: next),
        throwsA(isA<Object>()),
      );
      expect(await sent(fixture), first);
      expect(fixture.host.secrets.values, secrets);
    });

    test('because the keychain fails changes nothing', () async {
      await saved(keyed(old), key: old);
      final first = await sent(fixture);
      fixture.host.secrets.onChange = (name) {
        if (name == 'mcp_headers_web') throw StateError('locked');
      };
      await expectLater(
        saved(keyed(next, path: '/v2'), key: next),
        throwsStateError,
      );
      expect(await sent(fixture), first);
    });
  });

  test(
    'keys that an earlier version left in the settings are hidden',
    () async {
      final (server, asked) = await start();
      final clear = at(server, '/mcp?auth_token=$_key&team=blue');
      final plain = at(server, '/mcp?keyword=garden');
      await fixture.configure({
        'mcp_servers': {
          'other': {'url': '$plain', 'enabled': false},
          'web': {'url': '$clear', 'title': 'Search'},
        },
      });
      // The file that was there before the last change has it too.
      await fixture.configure({
        'agent': {'max_turns': 50},
      });
      fixture.mcp.start();
      await fixture.mcp.stop();
      final web = fixture.mcp.servers.last;
      expect(web.url, at(server, '/mcp?auth_token=***&team=blue'));
      expect(web.title, 'Search');
      expect(fixture.mcp.servers.first.url, plain);
      for (final file in Directory(fixture.kernel.home).listSync()) {
        if (file is File) {
          expect(
            latin1.decode(file.readAsBytesSync()),
            isNot(contains(_key)),
            reason: file.path,
          );
        }
      }
      expect(fixture.host.secrets.values, {'mcp_address_web': '$clear'});
      final settings = McpSettings(fixture.kernel);
      expect(await settings.addresses.of(settings.find('web')!), clear);
      expect(asked, isEmpty);
    },
  );

  test('it is in no message when the server is down', () async {
    final (server, _) = await start();
    final whole = at(server, '/mcp/sk-$_key-0002/sse');
    final saved = await fixture.mcp.save(McpServer(name: 'web', url: whole));
    expect(saved.url, at(server, '/mcp/***/sse'));
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    server.intercept = (request, _) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return true;
    };
    final down = await fixture.mcp.reconnect('web');
    expect(down.state, McpConnectionState.failed);
    expect(down.error, contains('/mcp/***/sse'));
    expect(down.error, isNot(contains(_key)));
  });
}
