import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/config/local_config.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

void main() {
  Map<String, Object?> onDisk(Fixture f, [String name = 'config.json']) =>
      jsonDecode(File('${f.home}/$name').readAsStringSync())
          as Map<String, Object?>;

  test('starts with the defaults and without a file', () {
    final f = Fixture.create();
    expect(f.config.snapshot.values, isEmpty);
    expect(f.config.value('approvals.mode'), 'manual');
    expect(f.config.value('no.such.key'), isNull);
    expect(File('${f.home}/config.json').existsSync(), isFalse);
  });

  test('every setting has a title, a description and a fitting default', () {
    void check(Object? node, String path) {
      final schema = node! as Map<String, Object?>;
      expect(schema['title'], isA<String>(), reason: path);
      final properties = schema['properties'] as Map<String, Object?>?;
      if (properties == null) {
        expect(schema['description'], isA<String>(), reason: path);
      }
      properties?.forEach((key, value) => check(value, '$path.$key'));
    }

    final f = Fixture.create();
    (f.config.schema['properties']! as Map<String, Object?>).forEach(
      (key, value) => check(value, key),
    );
    expect(() => f.config.patch(f.config.defaults), returnsNormally);
  });

  test('merges a patch, keeps the rest and tells everybody', () async {
    final f = Fixture.create();
    final events = <Catalog>[];
    f.kernel.events.stream.listen((event) {
      if (event is CatalogChanged) events.add(event.catalog);
    });
    await f.config.patch({
      'approvals': {'mode': 'smart'},
      'cron': {'enabled': false},
    });
    final hash = f.config.snapshot.hash;
    await f.config.patch({
      'approvals': {'mode': null},
    }, baseHash: hash);
    expect(f.config.value('approvals.mode'), 'manual');
    expect(f.config.value('cron.enabled'), false);
    expect(onDisk(f)['cron'], {'enabled': false});
    expect(events, [Catalog.config, Catalog.config]);
    expect(
      () => f.config.patch({}, baseHash: hash),
      refusedWith(RefusalReason.revisionConflict),
    );
  });

  test('a patch that changes nothing writes nothing', () async {
    final f = Fixture.create();
    await f.config.patch({
      'cron': {'enabled': false},
    });
    File('${f.home}/config.json').deleteSync();
    await f.config.patch({
      'cron': {'enabled': false},
    });
    expect(File('${f.home}/config.json').existsSync(), isFalse);
  });

  test('refuses values that do not fit and names the place', () async {
    final f = Fixture.create();
    await expectLater(
      f.config.patch({
        'approvals': {'mode': 'whatever'},
        'cron': {'enabled': 'yes'},
      }),
      throwsA(
        isA<RuntimeRefusal>().having(
          (e) => e.fields,
          'fields',
          {'approvals.mode', 'cron.enabled'}.toList(),
        ),
      ),
    );
    expect(f.config.snapshot.values, isEmpty);
  });

  test('refuses secrets by name and by look', () {
    final f = Fixture.create();
    for (final patch in [
      {
        'providers': {
          'x': {'api_key': 'abc'},
        },
      },
      {
        'model': {'default': 'sk-ant-api03-${'a1B2' * 12}'},
      },
    ]) {
      expect(
        () => f.config.patch(patch),
        refusedWith(RefusalReason.invalidParams),
      );
    }
  });

  test('keeps what a newer version wrote', () async {
    final f = Fixture.create(
      prepare: (home) => File('${home.path}/config.json').writeAsStringSync(
        '{"future": {"a": 1}, "cron": {"enabled": "maybe", "new": 2}}',
      ),
    );
    // The value of the wrong type counts as missing.
    expect(f.config.value('cron.enabled'), true);
    await f.config.patch({
      'approvals': {'mode': 'smart'},
    });
    expect(onDisk(f)['future'], {'a': 1});
    expect(onDisk(f)['cron'], {'enabled': 'maybe', 'new': 2});
  });

  group('a damaged file', () {
    test('is set aside and the backup takes over', () async {
      final f = Fixture.create();
      await f.config.patch({
        'approvals': {'mode': 'smart'},
      });
      await f.config.patch({
        'cron': {'enabled': false},
      });
      expect(onDisk(f, 'config.json.bak'), {
        'approvals': {'mode': 'smart'},
      });
      File('${f.home}/config.json').writeAsStringSync('{"approvals": {"mo');
      await f.restart();
      expect(f.config.value('approvals.mode'), 'smart');
      expect(onDisk(f), {
        'approvals': {'mode': 'smart'},
      });
      final aside = f.directory.listSync().whereType<File>().where(
        (file) => file.path.contains('/config.json.damaged-'),
      );
      expect(aside.single.readAsStringSync(), '{"approvals": {"mo');
    });

    test('without a backup means defaults', () {
      final f = Fixture.create(
        prepare: (home) =>
            File('${home.path}/config.json').writeAsBytesSync([0, 159, 146]),
      );
      expect(f.config.value('approvals.mode'), 'manual');
      expect(File('${f.home}/config.json').existsSync(), isFalse);
    });

    test('never replaces the backup', () async {
      final f = Fixture.create();
      await f.config.patch({
        'approvals': {'mode': 'smart'},
      });
      await f.config.patch({
        'cron': {'enabled': false},
      });
      // Damaged while the app runs; the next change saves the good state.
      File('${f.home}/config.json').writeAsStringSync('garbage');
      await f.config.patch({
        'cron': {'enabled': true},
      });
      expect(onDisk(f, 'config.json.bak'), {
        'approvals': {'mode': 'smart'},
      });
      expect(f.config.value('approvals.mode'), 'smart');
    });
  });

  test('many changes at once all arrive', () async {
    final f = Fixture.create();
    await Future.wait([
      for (var i = 0; i < 30; i++)
        f.config.patch({
          'providers': {
            'p$i': {'name': 'P$i', 'enabled': true},
          },
        }),
    ]);
    expect(onDisk(f)['providers'], hasLength(30));
    expect(LocalConfig(f.kernel).snapshot.hash, f.config.snapshot.hash);
    expect(
      f.directory.listSync().where((e) => e.path.contains('.tmp')),
      isEmpty,
    );
  });

  test('the values cannot be changed from outside', () {
    final f = Fixture.create();
    expect(() => f.config.defaults['x'] = 1, throwsUnsupportedError);
    expect(() => f.config.snapshot.values['x'] = 1, throwsUnsupportedError);
  });
}
