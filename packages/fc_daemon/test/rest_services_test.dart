import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/hosted_service.dart';
import 'support/moved_phone.dart';

/// MCP services of version 1 that 2.0.0 left out, cut or turned off are as they
/// were in version 1, unless the user has decided something about them.
void main() {
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('accounts'));

  JsonMap services() => phone.settings.object('mcp_servers')!;
  Map<String, String> keychain() => phone.host.secrets.values;

  /// Notes something in `state.db`, as the app does when it is used.
  void note(String key, String value) {
    final db = sqlite3.open('${phone.home}/state.db');
    db.execute('INSERT INTO state_meta (key, value) VALUES (?, ?)', [
      key,
      value,
    ]);
    db.close();
  }

  const search = 'https://search.example.com/mcp';
  const smith = 'https://smith.example.com/@owner/server/mcp';
  const long = 'https://long.example.com/s';

  test('they are on again, with their keys', () async {
    Object? left(String name) => services()[name];
    expect(left('search'), {'url': search, 'enabled': false});
    expect(left('typed'), containsPair('enabled', false));
    expect(left('pathway'), containsPair('enabled', false));
    expect(left('loud'), containsPair('enabled', false));
    // This one it did not take for a key.
    expect(left('long'), containsPair('enabled', true));
    for (final name in ['signed', 'smith', 'asleep']) {
      expect(services(), isNot(contains(name)));
    }
    await phone.moveRest();

    for (final (name, whole, shown) in [
      (
        'search',
        '$search?searchApiKey=address-key-0011',
        '$search?searchApiKey=***',
      ),
      (
        'smith',
        '$smith?api_key=address-key-0014&profile=home',
        '$smith?api_key=***&profile=home',
      ),
      (
        'pathway',
        'https://pathway.example.com/sk-address-key-0015/mcp',
        'https://pathway.example.com/***/mcp',
      ),
      ('long', '$long/0123456789abcdef0123456789abcdef/mcp', '$long/***/mcp'),
      (
        'loud',
        'http://loud.example.com/mcp?token=address-key-0016',
        'http://loud.example.com/mcp?token=***',
      ),
    ]) {
      expect(services()[name], {'url': shown, 'enabled': true});
      expect(keychain()['mcp_address_$name'], whole);
    }
    expect(services()['typed'], {
      'url': 'https://typed.example.com/mcp',
      'enabled': true,
    });
    expect(keychain(), isNot(contains('mcp_headers_typed')));
    expect(services()['signed'], {
      'url': 'https://signed.example.com/mcp',
      'enabled': true,
    });
    String basic(String user) => jsonEncode({
      'authorization': 'Basic ${base64Encode(utf8.encode(user))}',
    });
    expect(keychain()['mcp_headers_signed'], basic('me:password-0013'));
    // It was off in version 1 as well.
    expect(services()['asleep'], {
      'url': 'https://asleep.example.com/mcp',
      'enabled': false,
    });
    expect(keychain()['mcp_headers_asleep'], basic('me:password-0017'));
    // The user had turned off one of its tools.
    expect(phone.settings.object('approvals')!.object('tools'), {
      'mcp_signed_delete_all': 'deny',
    });

    const about = MigrationNoticeKind.addressNotEncrypted;
    expect(
      phone.report.later!.notices.map((it) => (it.kind, it.values['name'])),
      containsAll([(about, 'loud')]),
    );
    expect(
      phone.report.whole.notices.map((it) => it.kind),
      isNot(
        anyOf(
          contains(MigrationNoticeKind.mcpServerOff),
          contains(MigrationNoticeKind.toolRuleDropped),
        ),
      ),
    );
  });

  test('a key that could be read is nowhere but in the keychain', () async {
    await phone.moveRest();
    for (final file in Directory(phone.home).listSync(recursive: true)) {
      if (file is! File) continue;
      final text = latin1.decode(file.readAsBytesSync());
      for (final key in ['sk-address-key-0015', '0123456789abcdef0123']) {
        expect(text.contains(key), isFalse, reason: file.path);
      }
    }
  });

  test('also when a start of this version has hidden the keys', () async {
    await phone.useBeforeTheRest();
    expect(services()['pathway'], {
      'url': 'https://pathway.example.com/***/mcp',
      'enabled': false,
    });
    await phone.moveRest();
    final asNew = await phone.movedInByThisVersion();
    expect(services(), asNew.settings['mcp_servers']);
    expect((await phone.contents()).secrets, asNew.secrets);
  });

  test('what the user has removed, moved or turned off stays so', () async {
    phone.change({
      'mcp_servers': {
        'search': null,
        'pathway': null,
        'loud': {'url': 'http://loud.example.com/other', 'enabled': true},
        'fine': {'enabled': false},
        'rented': {'url': 'https://mcp.example.com/mcp'},
        'long': {'enabled': false},
      },
    });
    await phone.moveRest();
    expect(services(), isNot(anyOf(contains('search'), contains('pathway'))));
    expect(services()['loud'], {
      'url': 'http://loud.example.com/other',
      'enabled': true,
    });
    expect(services()['fine'], containsPair('enabled', false));
    expect(services()['rented'], {
      'url': 'https://mcp.example.com/mcp',
      'enabled': false,
    });
    // Its key is hidden all the same.
    expect(services()['long'], {'url': '$long/***/mcp', 'enabled': false});
    expect(
      keychain().keys,
      isNot(
        anyOf(
          contains('mcp_address_search'),
          contains('mcp_address_pathway'),
          contains('mcp_address_loud'),
          contains('mcp_headers_rented'),
        ),
      ),
    );
  });

  test('an address that the user has shortened stays short', () async {
    const place = 'https://fine.example.com/mcp';
    phone.changeOld({
      'mcp_servers': [
        // No key is in it, so 2.0.0 had left all of it.
        {'name': 'Fine', 'base_url': '$place?team=red'},
      ],
    });
    await phone.moveRest();
    expect(services()['fine'], {'url': place, 'enabled': true});
  });

  group('one that the user turned on without its key', () {
    setUp(
      () => phone.change({
        'mcp_servers': {
          'search': {
            'enabled': true,
            'agents': ['chef'],
          },
        },
      }),
    );

    test('gets it back', () async {
      await phone.moveRest();
      expect(services()['search'], {
        'url': '$search?searchApiKey=***',
        'enabled': true,
        'agents': ['chef'],
      });
      expect(keychain()['mcp_address_search'], endsWith('address-key-0011'));
    });

    test('stays as it is when it works with a token', () async {
      keychain()['mcp_token_search'] = 'typed-token-1';
      note('app.mcp.origin.search', 'https://search.example.com:443');
      note('app.mcp.tools.search', '{}');
      final before = services()['search'];
      await phone.moveRest();
      expect(services()['search'], before);
      expect(keychain(), isNot(contains('mcp_address_search')));
    });
  });

  group('one that 2.0.0 left out and the user has set up again', () {
    test('gets what 2.0.0 could not take', () async {
      phone.change({
        'mcp_servers': {
          'smith': {'url': smith, 'enabled': true},
          'signed': {'url': 'https://signed.example.com/mcp', 'enabled': true},
        },
      });
      await phone.moveRest();
      expect(services()['smith'], {
        'url': '$smith?api_key=***&profile=home',
        'enabled': true,
      });
      expect(keychain()['mcp_headers_signed'], contains('Basic '));
    });

    for (final (state, isThere) in [
      ('works', false),
      ('does not work', true),
    ]) {
      test('under another name comes back if that one $state', () async {
        phone.change({
          'mcp_servers': {
            'other': {'url': smith, 'enabled': true},
          },
        });
        if (!isThere) note('app.mcp.tools.other', '{}');
        await phone.moveRest();
        expect(services().containsKey('smith'), isThere);
        expect(services()['other'], {'url': smith, 'enabled': true});
      });
    }
  });

  test('one that was left out takes no name from another one', () async {
    // 2.0.0 gave the name to the second one, because it had not taken the first.
    phone
      ..changeOld({
        'mcp_servers': [
          {'name': 'Smith', 'base_url': '$smith?api_key=address-key-0014'},
          {'name': 'Smith', 'base_url': 'http://other.example.com/mcp'},
        ],
      })
      ..change({'mcp_servers': null})
      ..change({
        'mcp_servers': {
          'smith': {'url': 'http://other.example.com/mcp', 'enabled': true},
        },
      });
    await phone.moveRest();
    expect(services(), {
      'smith': {'url': 'http://other.example.com/mcp', 'enabled': true},
      'smith-2': {'url': '$smith?api_key=***', 'enabled': true},
    });
  });

  test('a hosted one works and can be changed after that', () async {
    final hosted = await HostedService.start();
    const place = '/@owner/server/mcp';
    const rest = '?api_key=${HostedService.key}&profile=home';
    phone
      ..changeOld({
        'mcp_servers': [
          {'name': 'Smith', 'base_url': hosted.at('$place$rest')},
        ],
      })
      ..change({'mcp_servers': null});
    await phone.moveRest();
    final (:node, channels: _) = await phone.start();
    final mcp = node.runtime.mcp;

    final service = await mcp.reconnect('smith');
    expect(service.state, McpConnectionState.ready, reason: service.error);
    expect(service.isEnabled, isTrue);
    expect('${service.url}', hosted.at('$place?api_key=***&profile=home'));
    expect(hosted.takeAsked(), {'$place$rest'});

    final off = await mcp.save(service.copyWith(isEnabled: false));
    expect(off.isEnabled, isFalse);
    expect(hosted.takeAsked(), isEmpty);
    final on = await mcp.save(off.copyWith(isEnabled: true));
    expect(on.state, McpConnectionState.ready, reason: on.error);
    expect(hosted.takeAsked(), {'$place$rest'});

    final edited = await mcp.save(
      McpServer(
        name: 'smith',
        url: Uri.parse(hosted.at('$place?api_key=***&profile=work')),
      ),
    );
    expect(edited.state, McpConnectionState.ready, reason: edited.error);
    expect(hosted.takeAsked(), {
      '$place?api_key=${HostedService.key}&profile=work',
    });
  });
}
