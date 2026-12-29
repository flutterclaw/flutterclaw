import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/auth/client_record.dart';
import 'package:fc_gateway/src/auth/client_store.dart';
import 'package:fc_gateway/src/auth/gateway_db.dart';
import 'package:test/test.dart';

const _any = {
  TokenPurpose.key,
  TokenPurpose.access,
  TokenPurpose.refresh,
  TokenPurpose.operator,
  TokenPurpose.node,
};

void main() {
  late ManualClock clock;
  late ClientStore store;

  setUp(() {
    clock = ManualClock(DateTime.utc(2027));
    store = ClientStore(GatewayDb.memory(), clock: clock);
  });

  tearDown(() => store.close());

  IssuedLogin login() => store.createLogin(
    label: 'Chrome on macOS',
    canApprove: true,
    canAdminister: false,
    address: '192.168.1.7',
  );

  String? owner(String token, [Set<TokenPurpose> purposes = _any]) =>
      store.verify(token, purposes: purposes)?.client.id;

  group('access keys', () {
    test('of another gateway can be taken over, once', () {
      const token = 'token-of-the-old-gateway';
      final client = store.importKey(label: 'Version 1', token: token)!;
      expect(owner(token), client.id);
      expect(client.canApprove, isTrue);
      expect(client.canAdminister, isFalse);
      expect(store.importKey(label: 'Again', token: token)?.id, client.id);
      expect(store.clients, hasLength(1));
      expect(store.importKey(label: 'None', token: ''), isNull);
      expect(store.importKey(label: 'Long', token: 'x' * 513), isNull);
      expect(store.clients, hasLength(1));
    });

    test('of another gateway can be as short as its owner wanted', () {
      final client = store.importKey(label: 'Version 1', token: '1234')!;
      expect(owner('1234'), client.id);
      expect(owner('123'), isNull);
      expect(owner(''), isNull);
    });

    test('work until they are deleted', () async {
      final key = store.createKey(label: 'Terminal');
      expect(key.token, matches(RegExp(r'^fcgw_[A-Za-z0-9_-]{43}$')));
      expect(owner(key.token), key.client.id);
      clock.advance(const Duration(days: 4000));
      expect(owner(key.token), key.client.id);

      final revoked = store.revoked.first;
      expect(store.revoke(key.client.id), isTrue);
      expect((await revoked).client.id, key.client.id);
      expect(owner(key.token), isNull);
      expect(store.revoke(key.client.id), isFalse);
    });

    test('are only good for their purpose', () {
      final key = store.createKey(label: 'x');
      expect(owner(key.token, {TokenPurpose.refresh}), isNull);
      expect(owner('${key.token}x'), isNull);
      expect(owner(key.token.substring(0, key.token.length - 1)), isNull);
      expect(owner(''), isNull);
      expect(owner('x' * 100000), isNull);
    });

    test('of a peer never carry rights over the phone', () {
      final key = store.createKey(
        label: 'Another agent',
        isPeer: true,
        canAdminister: true,
      );
      expect(key.client.canApprove, isFalse);
      expect(key.client.canAdminister, isFalse);
      final changed = store.update(
        key.client.id,
        canApprove: true,
        canAdminister: true,
      );
      expect(changed.principal().canApprove, isFalse);
      expect(changed.principal().canAdminister, isFalse);
    });

    test('can be replaced, which cuts off whoever uses the old one', () async {
      final key = store.createKey(label: 'x');
      final revoked = store.revoked.first;
      final fresh = store.rotateKey(key.client.id);
      await revoked;
      expect(owner(key.token), isNull);
      expect(owner(fresh), key.client.id);
      expect(
        () => store.rotateKey(login().client.id),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('sign-ins', () {
    test('need to be renewed after some hours', () {
      final first = login();
      expect(owner(first.accessToken), first.client.id);
      clock.advance(ClientStore.accessLifetime);
      expect(owner(first.accessToken), isNull);
      final second = store.renewLogin(first.refreshToken)!;
      expect(second.client.id, first.client.id);
      expect(owner(second.accessToken), first.client.id);
      expect(second.refreshToken, isNot(first.refreshToken));
    });

    test('end when nobody renews them for a month', () {
      final first = login();
      clock.advance(ClientStore.refreshLifetime);
      expect(store.renewLogin(first.refreshToken), isNull);
    });

    test('survive an answer that got lost', () {
      final first = login();
      // The client never saw the new tokens and tries again, days later.
      store.renewLogin(first.refreshToken);
      clock.advance(const Duration(days: 3));
      final again = store.renewLogin(first.refreshToken);
      expect(again, isNotNull);
      expect(owner(again!.accessToken), first.client.id);
    });

    test('survive two windows that renew at the same moment', () {
      final first = login();
      final a = store.renewLogin(first.refreshToken)!;
      expect(owner(a.accessToken), isNotNull);
      clock.advance(const Duration(seconds: 30));
      final b = store.renewLogin(first.refreshToken)!;
      expect(owner(a.accessToken), isNotNull);
      expect(owner(b.accessToken), isNotNull);
      expect(store.renewLogin(a.refreshToken), isNotNull);
      expect(store.renewLogin(b.refreshToken), isNotNull);
    });

    test('end for everybody when a used token shows up again', () async {
      final first = login();
      final second = store.renewLogin(first.refreshToken)!;
      expect(owner(second.accessToken), isNotNull);
      clock.advance(const Duration(minutes: 2));
      final revoked = store.revoked.first;
      expect(store.renewLogin(first.refreshToken), isNull);
      expect((await revoked).reason, RevokeReason.tokenReused);
      expect(owner(second.accessToken), isNull);
      expect(store.renewLogin(second.refreshToken), isNull);
      expect(store.clients, isEmpty);
    });

    test('renewing with the new token also proves that it arrived', () {
      final first = login();
      final second = store.renewLogin(first.refreshToken)!;
      final third = store.renewLogin(second.refreshToken)!;
      expect(owner(third.accessToken), isNotNull);
      clock.advance(const Duration(minutes: 2));
      expect(store.renewLogin(first.refreshToken), isNull);
      expect(store.clients, isEmpty);
    });

    test('an access token does not renew', () {
      final first = login();
      expect(store.renewLogin(first.accessToken), isNull);
      expect(owner(first.accessToken), isNotNull);
    });

    test('can be ended by the client with any of its tokens', () {
      final a = login();
      expect(store.signOut(a.refreshToken), isTrue);
      expect(owner(a.accessToken), isNull);
      final b = login();
      expect(store.signOut(b.accessToken), isTrue);
      expect(store.signOut(b.accessToken), isFalse);
    });

    test('do not leave old tokens behind', () {
      var current = login();
      for (var i = 0; i < 100; i++) {
        clock.advance(const Duration(hours: 13));
        current = store.renewLogin(current.refreshToken)!;
        expect(owner(current.accessToken), isNotNull);
      }
      expect(store.clients, hasLength(1));
    });
  });

  group('OpenClaw devices', () {
    const device = DeviceFacts(
      deviceId: 'd1',
      publicKey: 'k1',
      platform: 'macos',
      roles: {
        'operator': ['operator.read'],
      },
    );

    test('have one token per role', () {
      final client = store.saveDevice(
        device,
        label: 'Mac',
        canApprove: true,
        canAdminister: false,
      );
      final operator = store.issueDeviceToken(client.id, asNode: false);
      final node = store.issueDeviceToken(client.id, asNode: true);
      expect(operator, hasLength(43));
      expect(owner(operator, {TokenPurpose.operator}), client.id);
      expect(owner(operator, {TokenPurpose.node}), isNull);
      final fresh = store.issueDeviceToken(client.id, asNode: false);
      expect(owner(operator), isNull);
      expect(owner(fresh), client.id);
      expect(owner(node), client.id);
    });

    test('keep their token until they come with the one offered', () {
      final client = store.saveDevice(
        device,
        label: 'Mac',
        canApprove: true,
        canAdminister: false,
      );
      String offer() => store.offerDeviceToken(client.id, asNode: false);
      final first = offer();
      final node = store.offerDeviceToken(client.id, asNode: true);
      final unused = offer();
      final second = offer();
      // Every program of a computer signs in with the same key.
      expect(owner(first), client.id);
      expect(owner(unused), isNull);
      expect(owner(second), client.id);
      expect(owner(first), isNull);
      expect(owner(node), client.id);
      final third = offer();
      expect(owner(second), client.id);
      store.revokeDeviceToken(client.id, asNode: false);
      expect(owner(second), isNull);
      expect(owner(third), isNull);
    });

    test('are stored once, with the roles of all approvals', () {
      final first = store.saveDevice(
        device,
        label: 'Mac',
        canApprove: true,
        canAdminister: false,
      );
      final second = store.saveDevice(
        first.device!.withRole('node', const []),
        label: 'ignored',
        canApprove: true,
        canAdminister: true,
      );
      expect(second.id, first.id);
      expect(second.label, 'Mac');
      expect(second.canAdminister, isTrue);
      expect(store.findDevice('d1')!.device!.roles, {
        'operator': ['operator.read'],
        'node': <String>[],
      });
    });
  });

  group('on disk', () {
    late Directory home;
    late String path;

    setUp(() {
      home = Directory.systemTemp.createTempSync('fc_gateway');
      path = '${home.path}/state/gateway.db';
    });

    tearDown(() => home.deleteSync(recursive: true));

    test('everything survives a restart, and no secret is written', () async {
      final before = ClientStore(GatewayDb.open(path), clock: clock);
      final key = before.createKey(label: 'Key', canAdminister: true);
      final signedIn = before.createLogin(
        label: 'Browser',
        canApprove: false,
        canAdminister: false,
      );
      before.saveDevice(
        const DeviceFacts(deviceId: 'd', publicKey: 'p'),
        label: 'Device',
        canApprove: true,
        canAdminister: false,
      );
      before
        ..noteApp(key.client.id, 'Hermes Desktop 1.0.6')
        ..setFact('install_id', 'abc');
      clock.advance(const Duration(seconds: 10));
      before.verify(key.token, purposes: _any, address: '10.0.0.9');
      await before.close();

      final everything = [
        for (final file in Directory('${home.path}/state').listSync())
          if (file is File) String.fromCharCodes(file.readAsBytesSync()),
      ].join();
      for (final token in [
        key.token,
        signedIn.accessToken,
        signedIn.refreshToken,
      ]) {
        expect(everything, isNot(contains(token)));
        expect(everything, isNot(contains(token.substring(5))));
      }

      final after = ClientStore(GatewayDb.open(path), clock: clock);
      expect(after.clients.map((c) => c.label), ['Key', 'Browser', 'Device']);
      final found = after.find(key.client.id)!;
      expect(found.app, 'Hermes Desktop 1.0.6');
      expect(found.canAdminister, isTrue);
      expect(found.address, '10.0.0.9');
      expect(found.lastUsedAt, clock.now());
      expect(after.verify(key.token, purposes: _any), isNotNull);
      expect(after.verify(signedIn.accessToken, purposes: _any), isNotNull);
      expect(after.findDevice('d')!.device!.publicKey, 'p');
      expect(after.fact('install_id'), 'abc');
      await after.close();
    });

    test('sign-ins that ended meanwhile are forgotten', () async {
      final before = ClientStore(GatewayDb.open(path), clock: clock);
      before
        ..createLogin(label: 'Old', canApprove: true, canAdminister: false)
        ..createKey(label: 'Key');
      await before.close();
      clock.advance(const Duration(days: 31));
      final after = ClientStore(GatewayDb.open(path), clock: clock);
      expect(after.clients.map((c) => c.label), ['Key']);
      await after.close();
    });

    test('a damaged file is set aside', () async {
      File(path)
        ..createSync(recursive: true)
        ..writeAsStringSync('this is not a database, not even close' * 100);
      final store = ClientStore(GatewayDb.open(path), clock: clock);
      expect(store.clients, isEmpty);
      store.createKey(label: 'x');
      await store.close();
      expect(
        Directory('${home.path}/state').listSync().map((f) => f.path),
        contains(contains('gateway.db.damaged-')),
      );
    });
  });

  test('use is noted without writing every time', () {
    final key = store.createKey(label: 'x');
    store.verify(key.token, purposes: _any, address: '1.2.3.4');
    clock.advance(const Duration(seconds: 5));
    store.verify(key.token, purposes: _any, address: '1.2.3.5');
    expect(store.find(key.client.id)!.lastUsedAt, clock.now());
    expect(store.find(key.client.id)!.address, '1.2.3.5');
  });
}
