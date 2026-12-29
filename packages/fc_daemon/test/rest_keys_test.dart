import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// With which key, account and name a model of version 1 goes on where 2.0.0 had
/// lost or mixed up one of them, unless the user has decided about it since.
void main() {
  late MovedPhone phone;

  Object? modelOf(String agent) => phone.settingsOf(agent)['model'];
  List<String?> modelsOfChats() => [
    for (final row in phone.inHome('SELECT model FROM sessions ORDER BY id'))
      row['model'] as String?,
  ];
  List<Object?> idsAt(String provider) => [
    for (final key in phone.hintsAt(provider)) key['id'],
  ];
  String keychain() => jsonEncode(phone.host.secrets.values);

  group('the key of an account that was at OpenAI without saying so', () {
    const theirs = 'openai-key-0203';
    const lost = 'blank-key-0204';
    setUp(() => phone = MovedPhone('keys'));

    test('is with the one that was there already', () async {
      expect(phone.keysAt('openai'), [theirs]);
      expect(phone.settings['model'], isNull);
      await phone.moveRest();

      // The one of the model in use is tried first.
      expect(phone.keysAt('openai'), [lost, theirs]);
      expect(phone.settings.object('model')!['default'], 'openai/blank-1');
      expect(phone.settings['providers'], isNot(contains('custom')));
      expect(phone.report.notices, isEmpty);
    });

    test('goes behind those that the user has changed', () async {
      phone.typeKey(
        'openai',
        'typed-key-1',
        at: 'api.openai.com',
        isReserve: true,
      );
      final [first, second] = phone.hintsAt('openai');
      phone.showKeys('openai', [
        first,
        {...second, 'paused': true},
      ]);
      await phone.moveRest();
      expect(phone.keysAt('openai'), [theirs, 'typed-key-1', lost]);
      expect(idsAt('openai'), ['key-v1-1', 'typed', 'key-v1']);
      expect(phone.hintsAt('openai')[1]['paused'], isTrue);
    });

    test('comes alone when the user has removed the other one', () async {
      phone.disconnect('openai');
      await phone.moveRest();
      expect(phone.keysAt('openai'), [lost]);
      expect(idsAt('openai'), hasLength(1));
      expect(
        phone.settings['providers'],
        containsPair('openai', {'enabled': true}),
      );
      expect(phone.settings.object('model')!['default'], 'openai/blank-1');
    });

    test('stays away when the user has removed its account', () async {
      phone.disconnect('custom');
      await phone.moveRest();
      expect(phone.keysAt('openai'), [theirs]);
      // The other server of that account does not get it either.
      expect(phone.keysAt('c-example-com'), isEmpty);
      expect(keychain(), isNot(contains(lost)));
    });

    test('is stored once, whenever the keychain is locked', () async {
      MovedPhone make() => MovedPhone('keys')
        ..typeKey(
          'openai',
          'typed-key-1',
          at: 'api.openai.com',
          isReserve: true,
        );
      phone = make();
      await phone.moveRest();
      // Whoever opens the home corrects them.
      final shown = phone.hintsAt('openai');
      final done = await phone.contents();

      var isWhole = false;
      for (var uses = 0; !isWhole; uses++) {
        phone = make();
        try {
          await phone.moveRest(
            secrets: OpenForAWhile(phone.host.secrets, uses),
          );
          isWhole = true;
          expect(uses, greaterThan(4));
        } on MigrationPostponed {
          await phone.moveRest();
        }
        expect(phone.hintsAt('openai'), shown, reason: 'after $uses');
        expect((await phone.contents()).all, done.all, reason: 'after $uses');
      }
    });
  });

  group('the key that version 1 sent to a second server of an account', () {
    const key = 'groq-key-0205';
    setUp(() => phone = MovedPhone('keys'));

    test('is there, and its models stand in for others', () async {
      expect(phone.keysAt('nas-fritz-box'), [key]);
      expect(phone.keysAt('groq'), isEmpty);
      await phone.moveRest();
      expect(phone.keysAt('nas-fritz-box'), [key]);
      expect(phone.keysAt('groq'), [key]);
      expect(phone.settings.object('model')!['fallbacks'], [
        'openrouter/example/private-1',
        'groq/groq/compound',
        'nas-fritz-box/home-1',
        'bedrock/eu.example.claude-1',
        'c-example-com/lent-1',
      ]);
    });

    for (final (what, change) in [
      ('removed', () => phone.disconnect('nas-fritz-box')),
      (
        'replaced',
        () => phone.typeKey(
          'nas-fritz-box',
          'typed-key-1',
          at: 'nas.fritz.box:8080',
        ),
      ),
    ]) {
      test('stays away when the user has $what it', () async {
        change();
        await phone.moveRest();
        expect(phone.keysAt('groq'), isEmpty);
        expect(keychain(), isNot(contains(key)));
        expect(
          phone.settings.object('model')!['fallbacks'],
          isNot(contains('groq/groq/compound')),
        );
      });
    }

    test('stays away when that server has another one', () async {
      phone.typeKey('groq', 'typed-key-1', at: 'api.groq.com');
      await phone.moveRest();
      expect(phone.keysAt('groq'), ['typed-key-1']);
    });
  });

  group('the key of the account in use goes first', () {
    setUp(() => phone = MovedPhone('accounts'));
    const theirs = 'groq-key-0005';
    const own = 'groq-key-of-fast';

    test('when they are as 2.0.0 left them', () async {
      expect(phone.keysAt('groq'), [theirs, own]);
      await phone.moveRest();
      expect(phone.keysAt('groq'), [own, theirs]);
      expect(idsAt('groq'), ['key-v1-2', 'key-v1-1']);

      phone = MovedPhone('keys');
      expect(phone.keysAt('openrouter'), ['work-key-0201', 'private-key-0202']);
      await phone.moveRest();
      expect(phone.keysAt('openrouter'), ['private-key-0202', 'work-key-0201']);
      expect(phone.hintsAt('openrouter').map((key) => key['label']), [
        contains('0202'),
        'Work',
      ]);
    });

    test('unless the user has paused one', () async {
      final [first, second] = phone.hintsAt('groq');
      phone.showKeys('groq', [
        first,
        {...second, 'paused': true},
      ]);
      await phone.moveRest();
      expect(phone.keysAt('groq'), [theirs, own]);
    });
  });

  group('Amazon in a region that was written in capitals', () {
    const before = 'https://bedrock-runtime.us-east-1.amazonaws.com';
    const after = 'https://bedrock-runtime.eu-west-1.amazonaws.com';
    setUp(() => phone = MovedPhone('keys'));
    JsonMap amazon() => phone.settings.object('providers')!.object('bedrock')!;

    test('is there with its key and its models', () async {
      expect(amazon(), containsPair('base_url', before));
      await phone.moveRest();
      expect(amazon(), {
        'enabled': true,
        'base_url': after,
        'region': 'eu-west-1',
      });
      expect(phone.keysAt('bedrock'), ['bedrock-key-0206']);
      expect(phone.hintsAt('bedrock').single['host'], Uri.parse(after).host);
      expect(keychain(), isNot(contains(Uri.parse(before).host)));
      expect(modelOf('otto'), 'bedrock/eu.example.claude-1');
    });

    test('stays where the user has given it another key', () async {
      phone.typeKey('bedrock', 'typed-key-1', at: Uri.parse(before).host);
      final typed = amazon();
      await phone.moveRest();
      expect(amazon(), typed);
      expect(phone.keysAt('bedrock'), ['typed-key-1']);
    });
  });

  group('a model for which the user had picked an account', () {
    setUp(() => phone = MovedPhone('picked'));
    const agents = {
      'default': 'a-example-com/picked-1',
      'chef': 'a-example-com/gone-1',
      'nora': 'bedrock/us.example.claude-1',
    };

    test('is with the one that version 1 asked', () async {
      expect(modelOf('default'), 'b-example-com/picked-1');
      expect(modelOf('chef'), isNull);
      await phone.moveRest();
      expect(phone.settings.object('model')!['default'], agents['default']);
      expect(modelOf('default'), isNull, reason: 'it follows the default');
      expect(modelOf('chef'), agents['chef']);
      expect(modelOf('nora'), agents['nora']);
      expect(modelsOfChats(), [null, ...agents.values]);
      expect(phone.report.notices, isEmpty);
    });

    test('has its own key with it there', () async {
      expect(keychain(), isNot(contains('own-key-0306')));
      await phone.moveRest();
      expect(phone.keysAt('a-example-com'), ['first-key-0301', 'own-key-0306']);
      expect(phone.keysAt('b-example-com'), ['second-key-0302']);
    });

    test('has no key there that the user has removed with it', () async {
      for (final id in ['custom', 'custom-2', 'custom-3']) {
        phone.disconnect(id);
      }
      await phone.moveRest();
      expect(phone.keysAt('a-example-com'), ['first-key-0301']);
      expect(keychain(), isNot(contains('own-key-0306')));
    });

    test('stays where the user has put it since', () async {
      phone
        ..change({
          'model': {'default': 'b-example-com/other-1'},
        })
        ..changeAgent('chef', {'model': 'b-example-com/gone-1'})
        ..inHome(
          "UPDATE sessions SET model = 'b-example-com/other-1' "
          'WHERE model IS NOT NULL',
        );
      await phone.moveRest();
      expect(
        phone.settings.object('model')!['default'],
        'b-example-com/other-1',
      );
      expect(modelOf('chef'), 'b-example-com/gone-1');
      expect(modelsOfChats().nonNulls.toSet(), {
        'b-example-com/other-1',
        'a-example-com/gone-1',
      });
    });

    test('stays as it is in conversations that began since', () async {
      phone.inHome(
        "UPDATE sessions SET id = '20261215_100000_00000000' "
        "WHERE model = 'b-example-com/picked-1'",
      );
      await phone.moveRest();
      expect(modelsOfChats(), contains('b-example-com/picked-1'));
    });
  });

  test('an account comes back with the key it had in reserve', () async {
    phone = MovedPhone('picked');
    expect(keychain(), isNot(contains('qwen-key-0305')));
    await phone.moveRest();
    const id = 'dashscope-aliyuncs-com';
    expect(phone.keysAt(id), ['qwen-key-0305', 'spare-key-0307']);
    expect(phone.hintsAt(id).last['label'], 'Spare');
    expect(
      phone.settings.object('providers')!.keys,
      unorderedEquals([
        'a-example-com',
        'b-example-com',
        'bedrock',
        'bedrock-eu-west-1',
        id,
      ]),
    );
  });

  test('the name that Groq gives its own models stays', () async {
    phone = MovedPhone('keys');
    final before = modelOf('nora');
    expect(before, 'groq/groq/compound');
    await phone.moveRest();
    expect(modelOf('nora'), before);
    expect(modelsOfChats(), [
      null,
      'openai/blank-1',
      before,
      'bedrock/eu.example.claude-1',
      'c-example-com/lent-1',
    ]);
  });

  test('a server gets no other key than the one it had', () async {
    phone = MovedPhone('accounts')
      ..typeKey('b-example-com', 'typed-key-1', at: 'b.example.com');
    phone.host.secrets.values['mcp_token_rented'] = 'typed-token-1';
    await phone.moveRest();
    expect(phone.keysAt('b-example-com'), ['typed-key-1']);
    expect(phone.host.secrets.values['mcp_token_rented'], 'typed-token-1');
  });
}
