import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/kept_sign_ins.dart';
import 'package:flutterclaw/device/web/old_sign_ins.dart';

import '../../support/old_profiles.dart';
import 'fake_keys.dart';

SignIns _signIns({String value = 'made-up', String site = 'shop.test'}) =>
    SignIns([
      SiteSignIn(
        'https://$site',
        cookies: [
          WebCookie(
            name: 'member',
            value: value,
            domain: site,
            path: '/in',
            expires: DateTime.utc(2100),
            isSecure: true,
            isHttpOnly: true,
            sameSite: SameSite.strict,
          ),
          const WebCookie(name: 'plain'),
        ],
        storage: const {'basket': 'pears'},
      ),
    ]);

void main() {
  late Directory root;
  late Directory folder;
  late FakeKeys keys;
  final clock = ManualClock(DateTime.utc(2027, 1, 4, 9));

  setUp(() {
    root = Directory.systemTemp.createTempSync('fc_kept_sign_ins_');
    folder = Directory('${root.path}/${KeptSignIns.folder}');
    keys = FakeKeys();
  });
  tearDown(() => root.deleteSync(recursive: true));

  KeptSignIns shelf() => signInsIn(root, keys: keys, clock: clock);
  File fileOf(String name) => File('${folder.path}/$name.signin');

  test('are there after the app was closed, as they were', () async {
    await shelf().save('work', _signIns());
    final again = shelf();
    final listed = (await again.all()).single;
    expect((listed.name, listed.isReadable), ('work', true));
    expect(listed.sites, ['shop.test']);
    expect(listed.savedAt, clock.now());
    final read = (await again.read('work'))!;
    expect(read.toJson(), _signIns().toJson());
    expect(await again.read('other'), isNull);
  });

  test('no file says what is in it, and no two are alike', () async {
    final kept = shelf();
    await kept.save('work', _signIns());
    final first = fileOf('work').readAsBytesSync();
    await kept.save('work', _signIns());
    final second = fileOf('work').readAsBytesSync();
    final text = String.fromCharCodes(first);
    for (final secret in ['made-up', 'member', 'shop', 'pears', 'basket']) {
      expect(text, isNot(contains(secret)));
    }
    expect(first.sublist(20), isNot(second.sublist(20)));
    expect(folder.listSync(), hasLength(1));
    expect(keys.values.keys, [KeptSignIns.keyName]);
  });

  test('a file that was changed or renamed does not open', () async {
    final kept = shelf();
    await kept.save('work', _signIns());
    final bytes = fileOf('work').readAsBytesSync();
    fileOf('other').writeAsBytesSync(bytes);
    fileOf('short').writeAsBytesSync(bytes.sublist(0, 30));
    fileOf('empty').writeAsBytesSync(const []);
    fileOf('changed')
        .writeAsBytesSync(Uint8List.fromList(bytes)..[bytes.length - 1] ^= 1);
    expect(
      {for (final it in await kept.all()) it.name: it.isReadable},
      // The end of the last one is only looked at when somebody wants it.
      {
        'changed': false,
        'empty': false,
        'other': false,
        'short': false,
        'work': true,
      },
    );
    for (final name in ['changed', 'empty', 'other', 'short']) {
      await expectLater(
        kept.read(name),
        throwsA(
          isA<PhoneFailed>().having(
            (it) => it.message,
            'message',
            contains('cannot be read any more'),
          ),
        ),
      );
      expect(await kept.delete(name), isTrue);
    }
    expect((await kept.all()).single.name, 'work');
  });

  test('with another key they can only be deleted or replaced', () async {
    await shelf().save('work', _signIns());
    await shelf().save('home', _signIns());
    // As after the phone was restored from a backup.
    keys.values.clear();
    final kept = shelf();
    expect([for (final it in await kept.all()) it.isReadable], [false, false]);
    await expectLater(kept.read('work'), throwsA(isA<PhoneFailed>()));
    await kept.save('work', _signIns(site: 'new.test'));
    expect(await kept.delete('home'), isTrue);
    expect((await kept.all()).single.sites, ['new.test']);
  });

  test('a locked keychain loses nothing', () async {
    await shelf().save('work', _signIns());
    final kept = shelf();
    keys.isLocked = true;
    for (final use in <Future<Object?> Function()>[
      kept.all,
      () => kept.read('work'),
      () => kept.save('work', _signIns(site: 'new.test')),
    ]) {
      await expectLater(use(), throwsA(isA<PhoneFailed>()));
    }
    keys.isLocked = false;
    expect((await kept.all()).single.sites, ['shop.test']);
  });

  test('has a limit for one name and for all', () async {
    final kept = shelf();
    await kept.save('work', _signIns());
    await expectLater(
      kept.save('work', _signIns(value: 'x' * SignInShelf.mostBytes)),
      throwsA(isA<PhoneFailed>()),
    );
    expect((await kept.read('work'))!.toJson(), _signIns().toJson());

    for (var i = 1; i < SignInShelf.mostNames; i++) {
      await kept.save('n$i', _signIns());
    }
    await expectLater(
      kept.save('more', _signIns()),
      throwsA(isA<PhoneFailed>()),
    );
    await kept.save('work', _signIns(site: 'new.test'));
    expect(await kept.all(), hasLength(SignInShelf.mostNames));
  });

  test('a save that was cut off leaves the one before', () async {
    await shelf().save('work', _signIns());
    File('${folder.path}/work.signin.new').writeAsStringSync('half');
    final kept = shelf();
    expect(await kept.read('work'), isNotNull);
    expect(folder.listSync(), hasLength(1));
  });

  test('forgetting leaves neither files nor keys', () async {
    final old = Directory('${root.path}/old/${OldSignIns.folder}');
    keys.values[OldSignIns.keyName] = oldProfileKey;
    await writeOldProfile(old, 'before');
    final kept = shelf();
    await kept.save('work', _signIns());
    expect(await kept.all(), hasLength(2));
    await kept.forget();
    expect(folder.existsSync(), isFalse);
    expect(old.existsSync(), isFalse);
    expect(keys.values, isEmpty);
    expect(await kept.all(), isEmpty);
    expect(await shelf().all(), isEmpty);
    await kept.save('work', _signIns());
    expect(await kept.all(), hasLength(1));
  });

  test(
    'forgetting deletes the files also when the keychain is locked',
    () async {
      final kept = shelf();
      await kept.save('work', _signIns());
      keys.isLocked = true;
      await kept.forget();
      expect(folder.existsSync(), isFalse);
    },
  );

  test('a name never leads out of the folder', () async {
    for (final use in <Future<Object?> Function()>[
      () => shelf().read('../x'),
      () => shelf().delete('../x'),
      () => shelf().save('../x', _signIns()),
    ]) {
      await expectLater(use(), throwsA(isA<PhoneFailed>()));
    }
  });
}
