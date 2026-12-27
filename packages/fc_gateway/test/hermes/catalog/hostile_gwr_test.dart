import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/wire/params.dart';
import 'package:test/test.dart';

import 'harness_gwr.dart';

/// Values of the right type that a client could still send by mistake or on
/// purpose.
Iterable<Object?> _values(Param type, String session) => switch (type) {
  Param.text => [
    '',
    ' ',
    '..',
    '../../etc/passwd',
    '@file:/etc/',
    '/nope x',
    '\u0000',
    'x' * 5000,
    session,
    'enable',
    'add',
    'install',
    'full',
    'reasoning',
  ],
  Param.whole => [-1, 0, 1 << 60],
  Param.number => [-1.5, 1e300],
  Param.flag => [true, false],
  Param.list => [
    <Object?>[],
    [1, null],
    ['..', ''],
  ],
  Param.object => [
    <String, Object?>{},
    {'url': 5, 'command': 'sh'},
    {'url': 'file:///etc/passwd'},
    {'..': null},
  ],
  Param.any => [null, 'x', -1, <Object?>[], <String, Object?>{}],
};

void main() {
  test('no parameter value makes a method fail inside', () async {
    final catalog = await Methods.open();
    final session = (await catalog.phone.newSession()).id;
    var sent = 0;
    Future<void> send(String method, JsonMap params) async {
      sent++;
      try {
        final answer = await catalog.call(method, params);
        expect(
          '$answer',
          isNot(contains(catalog.phone.home)),
          reason: '$method $params',
        );
      } on RpcError catch (error) {
        expect(error.message, isNot(contains('Exception')), reason: method);
        expect(error.message, isNot(contains(catalog.phone.home)));
      }
    }

    for (final method in [...catalog.table.methods]) {
      final required = method.params.required;
      final types = {...required, ...method.params.optional};
      // Plausible values for what must be there, then one odd one at a time.
      final base = <String, Object?>{
        for (final MapEntry(:key, :value) in required.entries)
          key: key == 'session_id' ? session : _values(value, session).first,
      };
      for (final MapEntry(:key, :value) in types.entries) {
        for (final odd in _values(value, session)) {
          await send(method.name, {...base, key: odd});
        }
      }
    }
    expect(sent, greaterThan(300));
  });
}
