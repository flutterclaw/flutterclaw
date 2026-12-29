import 'dart:convert';
import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/kept_sign_ins.dart';
import 'package:flutterclaw/device/web/old_sign_ins.dart';
import 'package:logging/logging.dart';

import '../../support/old_profiles.dart';
import 'fake_keys.dart';

/// [oldProfile] by `openssl enc -aes-256-cbc -K 2a…2a -iv 000102…0f`, after
/// those 16 bytes.
const String _byOpenSsl =
    'AAECAwQFBgcICQoLDA0OD46OIUHidrK27wA1u/TZI6B9epbZTXLE/wsGA8+XcjtBlzA8/K3Us'
    'fY84sBNsUtcx62WWxslYO+jOiU+6iMSowGvWTsQyxwpxWo5W4BRHEMEz9W1DCEpBWl+IhAudy'
    'AjAld2Srv5ag9KdEtrWq68iAHRN6hM9RXlIcYe+QSaLqiVwLOZHlPDV2YfK7eBtLL1h6TI2y3'
    'gQV6Fem97oHcPicCHi5bTqYXrVRtUiqEVK1Fx44kRYhmLQlmzoW1+M10YCLlDI4XRo4NVVKA8'
    'akmvO4eAh2eoka0rxH5HdQ/WyrSW8e85pu0dKCtBhh9OhBxNciMA82Oz+C+HzcIzSH0DLDs=';

/// The browser profiles that version 1 has saved.
void main() {
  late Directory root;
  late Directory old;
  late FakeKeys keys;

  setUp(() {
    root = Directory.systemTemp.createTempSync('fc_old_sign_ins_');
    old = Directory('${root.path}/old/${OldSignIns.folder}');
    keys = FakeKeys()..values[OldSignIns.keyName] = oldProfileKey;
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<List<String>> names() async => [
    for (final it in await signInsIn(root, keys: keys).all()) it.name,
  ];

  test('the files of the tests are those of version 1', () async {
    expect(await encryptedAsBefore(jsonEncode(oldProfile())), _byOpenSsl);
  });

  test('come along with everything that was saved', () async {
    final file = await writeOldProfile(old, 'work');
    final before = file.readAsStringSync();
    final shelf = signInsIn(root, keys: keys);
    await shelf.settle();
    // Nobody needs the old ones any more.
    old.deleteSync(recursive: true);

    final saved = (await shelf.all()).single;
    expect((saved.name, saved.isReadable), ('work', true));
    expect(saved.sites, ['shop.test']);
    expect(saved.savedAt.toLocal(), DateTime(2026, 3, 4, 5, 6, 7));
    final site = (await shelf.read('work'))!.sites.single;
    expect(site.origin, 'https://shop.test');
    expect(site.storage, {'basket': 'pears'});
    final cookie = site.cookies.single;
    expect(
      (cookie.name, cookie.value, cookie.domain, cookie.path),
      ('member', 'made-up', 'shop.test', '/'),
    );
    expect(cookie.expires, DateTime.utc(2100));
    expect(cookie.isSecure && cookie.isHttpOnly, isTrue);
    expect(before, _byOpenSsl);
  });

  test('knows what version 1 did not know', () async {
    await writeOldProfile(
      old,
      'work',
      profile: {
        'version': 1,
        'domains': {
          'www.shop.test': {
            'cookies': [
              {'name': 'a', 'value': '1', 'domain': '', 'path': '/x'},
              {'name': 'b', 'value': '1', 'domain': 'www.shop.test'},
              {'name': 'c', 'value': '1; Domain=test'},
            ],
            'localStorage': <String, Object?>{},
          },
          'evil.test/../x y': {'cookies': <Object?>[]},
        },
      },
    );
    final shelf = signInsIn(root, keys: keys);
    final site = (await shelf.read('work'))!.sites.first;
    // It was empty for every page that was not open.
    expect(site.storage, isNull);
    expect([for (final it in site.cookies) it.name], ['a', 'b']);
    expect([for (final it in site.cookies) it.domain], [null, null]);
    expect(site.cookies.first.path, '/x');
  });

  test('stay as they are, and a name of today wins', () async {
    final file = await writeOldProfile(old, 'work');
    final before = file.readAsBytesSync();
    // This phone has gone through an earlier version 2 and saved something.
    final other = Directory('${root.path}/${KeptSignIns.folder}');
    final shelf = signInsIn(root, keys: keys);
    old.renameSync('${old.path}_');
    await shelf.save('work', const SignIns([SiteSignIn('https://new.test')]));
    expect(other.listSync(), hasLength(1));
    Directory('${old.path}_').renameSync(old.path);

    final next = signInsIn(root, keys: keys);
    expect((await next.all()).single.sites, ['new.test']);
    expect(file.readAsBytesSync(), before);
  });

  test('come along once', () async {
    await writeOldProfile(old, 'work');
    final shelf = signInsIn(root, keys: keys);
    await shelf.delete('work');
    expect(await names(), isEmpty);
  });

  test('begins again after it ended in the middle', () async {
    await writeOldProfile(old, 'a');
    await writeOldProfile(old, 'b');
    await signInsIn(root, keys: keys).settle();
    final folder = '${root.path}/${KeptSignIns.folder}';
    // As when the app was killed while it wrote the second.
    File('$folder/version_1_done').deleteSync();
    File('$folder/b.signin').renameSync('$folder/b.signin.new');
    expect(await names(), ['a', 'b']);
    expect(File('$folder/b.signin.new').existsSync(), isFalse);
  });

  test('what could not be written comes along as soon as it can', () async {
    await writeOldProfile(old, 'a');
    await writeOldProfile(old, 'b');
    final folder = Directory('${root.path}/${KeptSignIns.folder}');
    final shelf = signInsIn(root, keys: keys);
    // No file can take this place, as when the storage is full.
    final obstacle = Directory('${folder.path}/b.signin.new/x')
      ..createSync(recursive: true);
    expect(await shelf.settle(), isFalse);
    expect(await shelf.all(), isEmpty);

    obstacle.parent.deleteSync(recursive: true);
    expect(await shelf.settle(), isTrue);
    expect([for (final it in await shelf.all()) it.name], ['a', 'b']);
  });

  test('what was deleted does not come along again', () async {
    await writeOldProfile(old, 'a');
    await writeOldProfile(old, 'b');
    // This one has to be tried again.
    final obstacle = Directory('${root.path}/${KeptSignIns.folder}/b.signin/x')
      ..createSync(recursive: true);
    final shelf = signInsIn(root, keys: keys);
    expect([for (final it in await shelf.all()) it.name], ['a']);
    expect(await shelf.delete('a'), isTrue);
    expect(await shelf.all(), isEmpty);
    obstacle.parent.deleteSync(recursive: true);
    expect([for (final it in await shelf.all()) it.name], ['b']);
  });

  test('waits for a keychain that is locked', () async {
    await writeOldProfile(old, 'work');
    keys.isLocked = true;
    final shelf = signInsIn(root, keys: keys);
    await shelf.settle();
    await expectLater(shelf.all(), throwsA(isA<PhoneFailed>()));
    keys.isLocked = false;
    expect([for (final it in await shelf.all()) it.name], ['work']);
  });

  test('what cannot be read is left out, and nobody hears more', () async {
    final heard = StringBuffer();
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final logs = Logger.root.onRecord.listen(
      (it) => heard.writeln('${it.message} ${it.error}'),
    );
    addTearDown(() {
      Logger.root.level = level;
      return logs.cancel();
    });
    await writeOldProfile(old, 'fine');
    await writeOldProfile(old, 'foreign', key: '3b' * 32);
    await writeOldProfile(old, 'not a name');
    File('${old.path}/broken.enc').writeAsStringSync('hidden-9f3a');
    File('${old.path}/half.enc').writeAsStringSync(
      (await encryptedAsBefore('{"domains": {"hidden-9f3a": ')),
    );
    final whole = await encryptedAsBefore(jsonEncode(oldProfile()));
    // As when the app was killed while it wrote: not a whole block at the end.
    File('${old.path}/cut.enc').writeAsStringSync(whole.substring(0, 60));
    File('${old.path}/bytes.enc').writeAsBytesSync([0xff, 0xfe, 0x80]);
    expect(await names(), ['fine']);
    expect('$heard', contains('1 of 7 browser profiles taken over'));
    for (final secret in ['hidden-9f3a', 'made-up', 'pears', oldProfileKey]) {
      expect('$heard', isNot(contains(secret)));
    }
  });
}
