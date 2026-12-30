import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// What 2.0.0 had turned off and stays off has the reason of this version. 2.0.0
/// gave another one or none, and the app has only words for that.
void main() {
  late MovedPhone phone;
  setUp(() => phone = MovedPhone('moved'));

  group('an account', () {
    const kind = MigrationNoticeKind.providerOff;
    const id = 'llm-example-com';

    /// Has an account at [address], and what 2.0.0 made of it under this [id].
    void had(String address, {String id = id, String? cleaned}) => phone
      ..changeOld({
        'provider_credentials': {
          'custom:own': {'api_base': address, 'label': 'Mine'},
        },
      })
      ..change({
        'providers': {
          id: {
            'enabled': false,
            'name': 'Mine',
            'base_url': cleaned,
            'wire': 'openai_chat',
          },
        },
      })
      ..hadSaid(kind, {'name': id});

    List<(Object?, Object?)> told(String id) => [
      for (final MigrationNotice(:values) in phone.report.whole.notices.where(
        (it) => it.kind == kind && it.values['name'] == id,
      ))
        (values['name'], values['reason']),
    ];

    for (final (address, reason) in const [
      ('https://me:pw@llm.example.com/v1', 'password'),
      ('https://llm.example.com/v1?team=red', 'query'),
    ]) {
      test('with a $reason in its address says so', () async {
        had(address, cleaned: 'https://llm.example.com/v1');
        final before = phone.settings;
        await phone.moveRest();
        expect(told(id), [(id, reason)]);
        expect(
          phone.settings.object('providers')![id],
          before.object('providers')![id],
        );
      });
    }

    test('without an address says so', () async {
      had('nowhere', id: 'custom');
      await phone.moveRest();
      expect(told('custom'), [('custom', 'noAddress')]);
    });

    test('that the user has turned on or removed is not said again', () async {
      for (final now in <JsonMap?>[
        {'enabled': true},
        null,
      ]) {
        phone = MovedPhone('moved');
        had('https://me:pw@$id/v1', cleaned: 'https://$id/v1');
        phone.change({
          'providers': {id: now},
        });
        await phone.moveRest();
        expect(told(id), [(id, null)]);
        expect(
          (phone.report.later?.notices ?? const []).map((it) => it.kind),
          isNot(contains(kind)),
        );
      }
    });
  });

  group('a service', () {
    const kind = MigrationNoticeKind.mcpServerOff;

    /// Had [service] in version 1, of which 2.0.0 made [entry] and gave this
    /// [reason] for it. It called it [name].
    void had(
      JsonMap service, {
      JsonMap? entry,
      required String name,
      required String reason,
    }) => phone
      ..changeOld({
        'mcp_servers': [
          {'transport_type': 'http', ...service},
        ],
      })
      ..change({'mcp_servers': null})
      ..change({
        'mcp_servers': {name: ?entry},
      })
      ..hadSaid(kind, {'server': name, 'reason': reason});

    List<Object?> reasonsOf(String name) => [
      for (final notice in phone.report.whole.notices)
        if (notice.kind == kind && notice.values['server'] == name)
          notice.values['reason'],
    ];

    test('without an address says so', () async {
      had(
        {'name': 'My notes', 'base_url': 'notes'},
        name: 'My notes',
        reason: 'address',
      );
      await phone.moveRest();
      expect(reasonsOf('My notes'), ['noAddress']);
    });

    test('that the user has set up since says nothing', () async {
      had(
        {'name': 'My notes', 'base_url': 'notes'},
        name: 'My notes',
        reason: 'address',
      );
      phone.change({
        'mcp_servers': {
          'my-notes': {'url': 'https://notes.example.com/mcp', 'enabled': true},
        },
      });
      await phone.moveRest();
      expect(reasonsOf('My notes'), isEmpty);
    });

    // A letter that no header may have.
    const headers = {'X-Token': 'ñ'};
    for (final (address, reason) in const [
      ('http://loud.example.com/mcp', 'address'),
      ('https://loud.example.com/mcp', 'headers'),
    ]) {
      void hadLoud() => had(
        {'name': 'loud', 'base_url': address, 'headers': headers},
        entry: {'url': address, 'enabled': false},
        name: 'loud',
        reason: reason,
      );

      test(
        'with a header that cannot be sent says it once, after $reason',
        () async {
          hadLoud();
          await phone.moveRest();
          expect(reasonsOf('loud'), ['headers']);
          final later = phone.report.later?.notices ?? const [];
          expect(
            later.where((it) => it.kind == kind),
            hasLength(reason == 'headers' ? 0 : 1),
          );
        },
      );

      test('that the user has turned on is not off, after $reason', () async {
        hadLoud();
        phone.change({
          'mcp_servers': {
            'loud': {'enabled': true},
          },
        });
        await phone.moveRest();
        expect(reasonsOf('loud'), isEmpty);
      });
    }
  });
}
