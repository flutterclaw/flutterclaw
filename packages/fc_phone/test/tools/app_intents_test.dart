import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

/// Starting other apps with data.
void main() {
  late Harness h;
  setUp(() => h = Harness());

  JsonMap intent(JsonMap more) => {'action': 'intent', ...more};

  test('starts what was asked for, in the app it names', () async {
    final result = await h.ok(
      'open',
      intent({
        'intent': 'android.intent.action.SEND',
        'type': 'text/plain',
        'app': 'maps',
        'extras': {'android.intent.extra.TEXT': 'Hi', 'n': 3, 'ok': true},
      }),
    );

    expect(result['started'], 'Maps');
    final started = h.phone.apps.pages!.started.single;
    expect(started.action, 'android.intent.action.SEND');
    expect(started.appId, 'com.example.maps');
    expect(started.extras, {
      'android.intent.extra.TEXT': 'Hi',
      'n': 3,
      'ok': true,
    });
  });

  test('a card says the app and all of the data', () async {
    final card = await h.card(
      'open',
      intent({
        'target': 'mailto:v@example.org',
        'intent': 'android.intent.action.SENDTO',
        'type': 'text/plain',
        'extras': {
          'android.intent.extra.SUBJECT': 'Trip\nTo: somebody else',
          'android.intent.extra.CC': ['a@example.org', 'b@example.org'],
        },
      }),
    );

    expect(card.action, startsWith('Start another app with data: “Maps”'));
    expect(card.facts.content!.split('\n'), [
      '“Maps”',
      'App com.example.maps',
      'What to do: Write to this address',
      'Address: mailto:v@example.org',
      'Kind of data: text/plain',
      '“android.intent.extra.SUBJECT” is Trip',
      '    To: somebody else',
      '“android.intent.extra.CC” is a@example.org',
      '    b@example.org',
    ]);
    expect(card.scopeLabel, 'starting “Maps” with exactly this data');
    expect(card.facts.canBeUndone, isFalse);
    expect(h.phone.apps.pages!.started, isEmpty);
  });

  test('always counts for the same data only', () async {
    Future<String?> scope(JsonMap more) async =>
        (await h.card('open', intent({'target': 'geo:0,0', ...more}))).scope;

    final first = await scope({
      'extras': {'n': 1},
    });
    expect(first, isNotNull);
    expect(
      await scope({
        'extras': {'n': 1},
      }),
      first,
    );
    for (final other in <JsonMap>[
      {},
      {
        'extras': {'n': 2},
      },
      {
        'extras': {'n': '1'},
      },
      {
        'extras': {'n': 1},
        'target': 'geo:0,1',
      },
      {
        'extras': {'n': 1},
        'intent': 'a.b.C',
      },
    ]) {
      expect(await scope(other), isNot(first), reason: '$other');
    }
  });

  test(
    'an app about money is started only when the card has named it',
    () async {
      h.phone.apps.installed.add(
        const PhoneApp(id: 'com.my.bank', name: 'My Bank', care: AppCare.money),
      );
      h.phone.apps.pages!.target = const AppTarget(
        id: 'com.my.bank',
        name: 'My Bank',
      );
      final call = intent({'target': 'https://bank.example/pay'});
      expect(await h.refused('open', call), contains('My Bank by name'));
      expect(h.phone.apps.pages!.started, isEmpty);
      final card = await h.card('open', call);
      expect(card.isDecidedOnPhone, isTrue);
      expect(card.action, contains('is about your money'));
    },
  );

  test('says when the user will be asked for the app', () async {
    h.phone.apps.pages!.target = const AppTarget(
      id: 'android',
      name: 'Android System',
      isChoice: true,
    );
    final card = await h.card(
      'open',
      intent({'intent': 'com.example.ACTION_SCAN'}),
    );
    expect(card.action, startsWith('Start an app that you choose'));
    expect(card.action, contains('What to do: “com.example.ACTION_SCAN”'));
    expect(card.action, isNot(contains('Android System')));
    expect(card.scope, isNull);
  });

  test('refuses what agents must not start, whatever leads there', () async {
    for (final id in ['ai.flutterclaw.flutterclaw', 'com.android.keyguard']) {
      h.phone.apps.pages!.target = AppTarget(id: id, name: 'It');
      final message = await h.refused('open', intent({'target': 'geo:0,0'}));
      expect(message, contains('not for agents'), reason: id);
      await expectLater(
        h.card('open', intent({'target': 'geo:0,0'})),
        throwsA(anything),
      );
      await h.refused('open', intent({'app': id, 'intent': 'a.b.C'}));
      await h.refused('open', {'action': 'pages', 'target': id});
    }
    expect(h.phone.apps.pages!.started, isEmpty);
  });

  test('refuses addresses and data that do not belong there', () async {
    for (final arguments in <JsonMap>[
      {},
      {'app': 'maps'},
      {'page': 'com.example.A', 'intent': 'a.b.C'},
      {'target': 'file:///data/data/x'},
      {'target': 'intent:#Intent;end'},
      {'target': 'flutterclaw://pair'},
      {'target': 'javascript:alert(1)'},
      {'target': 'tel:*21*123%23'},
      {'target': 'example.org'},
      {'intent': 'VIEW me'},
      {'app': 'nothing here', 'intent': 'a.b.C'},
      {
        'intent': 'a.b.C',
        'extras': {
          'a': {'b': 1},
        },
      },
      {
        'intent': 'a.b.C',
        'extras': {'bad name': 1},
      },
      {
        'intent': 'a.b.C',
        'extras': {'a': 'x' * 2001},
      },
    ]) {
      await h.refused('open', intent(arguments));
    }
    h.phone.apps.pages!.target = null;
    expect(
      await h.refused('open', intent({'target': 'geo:0,0'})),
      contains('No app on this phone'),
    );
    expect(h.phone.apps.pages!.started, isEmpty);
  });

  test('says which pages an app offers, the open ones first', () async {
    h.phone.apps.pages!.declared['com.example.maps'] = const [
      AppPage(name: 'com.example.maps.About'),
      AppPage(
        name: 'com.example.maps.Search',
        label: 'Search',
        actions: ['android.intent.action.VIEW'],
        addresses: ['geo:'],
      ),
    ];
    final answer = await h.ok('open', {'action': 'pages', 'target': 'Maps'});

    expect(answer['app'], 'com.example.maps');
    expect(answer['pages'], [
      {
        'page': 'com.example.maps.Search',
        'label': 'Search',
        'intents': ['android.intent.action.VIEW'],
        'addresses': ['geo:'],
      },
      {'page': 'com.example.maps.About'},
    ]);
    expect(
      await h.refused('open', {'action': 'pages', 'target': 'com.gone.app'}),
      contains('no app com.gone.app'),
    );
  });
}
