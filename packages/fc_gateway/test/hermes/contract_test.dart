import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/methods/session_methods.dart';
import 'package:fc_gateway/src/hermes/wire/method_table.dart';
import 'package:fc_gateway/src/hermes/wire/params.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';
import '../support/hermes_schemas.dart';

/// Missing parameters are refused by the handler, in its own words. For
/// `process.stop` the document leaves the session open, and Hermes refuses a call
/// without one.
const Set<String> _checksItself = {'client.activity', 'process.stop'};

/// Fields the document does not have, see `docs/architecture/hermes.md`.
const Map<String, Set<String>> _ours = {
  'prompt.submit': {'deliver'},
};

void main() {
  test('the methods take exactly what the published document says', () async {
    final lab = await Lab.open();
    final table = MethodTable(lab.context);
    addSessionMethods(table, questions: () => throw StateError('not asked'));
    final schemas = HermesSchemas.shared;
    expect(
      table.methods.map((method) => method.name),
      unorderedEquals(schemas.methods),
    );
    expect(
      [
        for (final method in table.methods)
          if (method.family == MethodFamily.shared) method.name,
      ],
      unorderedEquals(
        schemas.methods.where((name) => !schemas.isCanonical(name)),
      ),
    );
    for (final method in table.methods) {
      final published = schemas.paramsOf(method.name);
      final known = published.object('properties') ?? const {};
      expect(
        {...method.params.required.keys, ...method.params.optional.keys},
        {
          ...known.keys.toSet().difference({'profile'}),
          ...?_ours[method.name],
        },
        reason: method.name,
      );
      if (!_checksItself.contains(method.name)) {
        expect(
          method.params.required.keys,
          unorderedEquals(published.list('required')),
          reason: method.name,
        );
      }
    }
  });

  test('no call of a client breaks the server', () async {
    final lab = await Lab.open();
    final client = await lab.connect();
    final id = await client.create();
    const values = <Object?>[
      null,
      '',
      0,
      -1,
      1.5,
      true,
      <Object?>[],
      <String, Object?>{},
      ['\u0000', null, 7],
      {
        'a': {'b': <Object?>[]},
      },
      '../../etc/passwd',
      '\u{1F980}\u202e',
      9007199254740993,
    ];
    final calls = <(String, JsonMap)>[];
    for (final method in HermesSchemas.shared.methods) {
      final params = HermesSchemas.shared.paramsOf(method);
      final names = [...?params.object('properties')?.keys];
      for (final value in values) {
        calls.add((method, {for (final name in names) name: value}));
        for (final name in names) {
          calls.add((
            method,
            {
              for (final required in params.list('required').cast<String>())
                required: required == 'session_id' ? id : 'x',
              name: value,
            },
          ));
        }
      }
    }
    final broken = <String>[];
    for (final (method, params) in calls) {
      try {
        await client.request(method, params);
      } on Refused catch (refused) {
        if (refused.code == RpcError.internalErrorCode) {
          broken.add('$method $params');
        }
      }
    }
    expect(broken, isEmpty);
    expect(await client.call('ping'), {'pong': true});
  });
}
