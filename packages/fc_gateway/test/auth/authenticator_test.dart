import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/auth/authenticator.dart';
import 'package:fc_gateway/src/auth/client_record.dart';
import 'package:fc_gateway/src/auth/client_store.dart';
import 'package:fc_gateway/src/auth/gateway_db.dart';
import 'package:fc_gateway/src/auth/setup_codes.dart';
import 'package:fc_gateway/src/auth/ticket_office.dart';
import 'package:fc_gateway/src/server/request.dart';
import 'package:fc_openclaw/fc_openclaw.dart' as openclaw;
import 'package:test/test.dart';

void main() {
  late ManualClock clock;
  late ClientStore clients;
  late TicketOffice tickets;
  late Authenticator auth;
  late ({ClientRecord client, String token}) key;

  setUp(() {
    clock = ManualClock();
    clients = ClientStore(GatewayDb.memory(), clock: clock);
    tickets = TicketOffice(clock);
    auth = Authenticator(clients, tickets, clock);
    key = clients.createKey(label: 'Key');
  });

  tearDown(() => clients.close());

  GatewayRequest request({
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    Peer peer = const Peer(address: '192.168.1.7'),
  }) => GatewayRequest.fromCall(
    HttpCall('GET', '/api/ws', headers: headers, query: query),
    peer: peer,
  );

  test('the app is its own credential', () {
    final caller = auth.ofRequest(request(peer: Peer.thisApp)).caller!;
    expect(caller.isApp, isTrue);
    expect(caller.principal.canAdminister, isTrue);
  });

  test('a request can carry its token in two headers', () {
    for (final headers in [
      {'Authorization': 'Bearer ${key.token}'},
      {'Authorization': 'bearer   ${key.token} '},
      {'X-Hermes-Session-Token': key.token},
      {
        'Authorization': 'Bearer ${key.token}',
        'X-Hermes-Session-Token': 'null',
      },
      {'Authorization': 'Basic eDp5', 'X-Hermes-Session-Token': key.token},
    ]) {
      final result = auth.ofRequest(request(headers: headers));
      expect(result.caller?.id, key.client.id, reason: '$headers');
    }
    for (final headers in [
      <String, String>{},
      {'X-Hermes-Session-Token': 'null'},
      {'Authorization': 'Bearer null'},
      {'Authorization': 'Bearer '},
    ]) {
      final result = auth.ofRequest(request(headers: headers));
      expect(result, isA<NoCredential>(), reason: '$headers');
    }
    expect(
      auth.ofRequest(request(headers: {'Authorization': 'Bearer wrong'})),
      isA<BadCredential>(),
    );
    // Not in the URL, where a log would keep it.
    expect(
      auth.ofRequest(request(query: {'token': key.token})),
      isA<NoCredential>(),
    );
  });

  group('a short key of version 1', () {
    AuthResult come(String token, {String from = '192.168.1.7'}) =>
        auth.ofRequest(
          request(
            headers: {'Authorization': 'Bearer $token'},
            peer: Peer(address: from),
          ),
        );
    setUp(() => clients.importKey(label: 'Old', token: '4321'));

    test('is not found by trying one after the other', () {
      for (var i = 0; i < 8; i++) {
        expect(come('100$i'), isA<BadCredential>());
      }
      expect(come('4321'), isA<BadCredential>());
      expect(come('4321', from: '192.168.1.8'), isA<Authenticated>());
      expect(come(key.token), isA<Authenticated>());
      clock.advance(const Duration(seconds: 61));
      expect(come('4321'), isA<Authenticated>());
    });

    test('nor from many addresses', () {
      for (var i = 0; i < 30; i++) {
        expect(come('10$i', from: '192.168.1.${10 + i}'), isA<BadCredential>());
      }
      expect(come('4321', from: '192.168.1.99'), isA<BadCredential>());
      expect(come(key.token, from: '192.168.1.99'), isA<Authenticated>());
      clock.advance(const Duration(seconds: 61));
      expect(come('4321', from: '192.168.1.99'), isA<Authenticated>());
    });

    test('works as often as somebody comes with it', () {
      for (var i = 0; i < 100; i++) {
        expect(come('4321'), isA<Authenticated>());
      }
    });
  });

  test('a refresh token opens nothing', () {
    final login = clients.createLogin(
      label: 'x',
      canApprove: true,
      canAdminister: false,
    );
    expect(
      auth.ofRequest(
        request(headers: {'Authorization': 'Bearer ${login.refreshToken}'}),
      ),
      isA<BadCredential>(),
    );
    final result = auth.ofRequest(
      request(headers: {'Authorization': 'Bearer ${login.accessToken}'}),
    );
    expect(result.caller!.expiresAt, login.expiresAt);
  });

  test('a key of another agent works on the API server only', () {
    final peer = clients.createKey(label: 'Agent', isPeer: true);
    final withKey = request(headers: {'Authorization': 'Bearer ${peer.token}'});
    expect(auth.ofRequest(withKey), isA<BadCredential>());
    expect(auth.ofApiKey(withKey).caller!.principal.canApprove, isFalse);
    expect(
      auth
          .ofApiKey(request(headers: {'Authorization': 'Bearer ${key.token}'}))
          .caller!
          .id,
      key.client.id,
    );
  });

  group('an upgrade', () {
    AuthResult upgrade({String? protocols, Map<String, String>? query}) =>
        auth.ofUpgrade(
          request(
            headers: {'sec-websocket-protocol': ?protocols},
            query: query ?? const {},
          ),
        );
    String ticket() => tickets.issue(Caller.of(key.client));

    test('takes a ticket among its protocols', () {
      final result = upgrade(
        protocols: 'hermes-gateway-v1, hermes-gateway-ticket.${ticket()}',
      ) as Authenticated;
      expect(result.caller.id, key.client.id);
      // Never the ticket: the answer of a server may be logged.
      expect(result.protocol, 'hermes-gateway-v1');
    });

    test('refuses protocols that do not add up', () {
      for (final protocols in [
        'hermes-gateway-ticket.${ticket()}',
        'hermes-gateway-v1, hermes-gateway-ticket.${ticket()}, '
            'hermes-gateway-ticket.${ticket()}',
        'hermes-gateway-v1, hermes-gateway-v1, '
            'hermes-gateway-ticket.${ticket()}',
        'hermes-gateway-v1, hermes-gateway-ticket.',
        'hermes-gateway-v1, hermes-gateway-ticket.nonsense',
      ]) {
        expect(
          upgrade(protocols: protocols),
          isA<BadCredential>(),
          reason: protocols,
        );
      }
    });

    test('takes a ticket or a token from the URL', () {
      final byTicket = upgrade(query: {'ticket': ticket()}) as Authenticated;
      expect(byTicket.caller.id, key.client.id);
      expect(byTicket.protocol, isNull);
      final byToken = upgrade(
        query: {'token': key.token},
        protocols: 'hermes-gateway-v1',
      ) as Authenticated;
      expect(byToken.caller.id, key.client.id);
      expect(byToken.protocol, 'hermes-gateway-v1');
      expect(upgrade(), isA<NoCredential>());
      expect(
        upgrade(protocols: 'hermes-gateway-v1', query: {'token': 'null'}),
        isA<NoCredential>(),
      );
    });

    test('works once and for half a minute', () {
      final used = ticket();
      expect(upgrade(query: {'ticket': used}), isA<Authenticated>());
      expect(upgrade(query: {'ticket': used}), isA<BadCredential>());
      final old = ticket();
      clock.advance(const Duration(seconds: 31));
      expect(upgrade(query: {'ticket': old}), isA<BadCredential>());
    });

    test('is refused when the client was signed out meanwhile', () {
      final open = ticket();
      clients.revoke(key.client.id);
      expect(upgrade(query: {'ticket': open}), isA<BadCredential>());
    });

    test('has the rights the client has now', () {
      final open = ticket();
      clients.update(key.client.id, canAdminister: true);
      final result = upgrade(query: {'ticket': open});
      expect(result.caller!.principal.canAdminister, isTrue);
    });
  });

  test('a client on this phone is known as such on every way in', () {
    const here = Peer(address: '127.0.0.1', isLoopback: true);
    // The page of a browser may use the address in the Wi-Fi as well.
    const byWifi = Peer(address: '192.168.1.40', isOnThisPhone: true);
    const elsewhere = Peer(address: '192.168.1.7');
    for (final (peer, isHere) in [
      (here, true),
      (byWifi, true),
      (elsewhere, false),
    ]) {
      final withToken = {'authorization': 'Bearer ${key.token}'};
      // It could have asked for the ticket at another address.
      final ticket = tickets.issue(
        Caller.of(key.client, isOnThisPhone: !isHere),
      );
      for (final result in [
        auth.ofRequest(request(headers: withToken, peer: peer)),
        auth.ofApiKey(request(headers: withToken, peer: peer)),
        auth.ofToken(key.token, peer),
        auth.ofUpgrade(request(query: {'token': key.token}, peer: peer)),
        auth.ofUpgrade(request(query: {'ticket': ticket}, peer: peer)),
      ]) {
        final caller = result.caller!;
        expect(caller.principal.isOnThisPhone, isHere);
        expect(auth.refreshed(caller)!.principal.isOnThisPhone, isHere);
      }
    }
    expect(Caller.app.principal.isOnThisPhone, isFalse);
  });

  test('a long connection learns about changes and sign-outs', () {
    final caller = Caller.of(key.client);
    clients.update(key.client.id, canApprove: false);
    expect(auth.refreshed(caller)!.principal.canApprove, isFalse);
    clients.revoke(key.client.id);
    expect(auth.refreshed(caller), isNull);
    expect(auth.refreshed(Caller.app), same(Caller.app));
  });

  group('setup codes', () {
    test('are understood by OpenClaw clients', () {
      final desk = SetupCodeDesk(clock: clock);
      final code = desk.create();
      final text = code.encode([
        Uri.parse('ws://192.168.1.40:18789/'),
        Uri.parse('ws://pixel.local:18789'),
      ]);
      final parsed = openclaw.SetupCode.parse(text, clock: clock);
      expect(parsed.bootstrapToken, code.token);
      expect(parsed.expiresAt, code.expiresAt);
      expect(parsed.addresses.map((a) => a.toString()), [
        contains('192.168.1.40:18789'),
        contains('pixel.local:18789'),
      ]);
      desk.close();
    });

    test('work once and for ten minutes', () {
      final desk = SetupCodeDesk(clock: clock);
      final code = desk.create();
      expect(desk.redeem('other'), isNull);
      expect(desk.redeem(code.token)?.id, code.id);
      expect(desk.redeem(code.token), isNull);
      final old = desk.create();
      clock.advance(const Duration(minutes: 11));
      expect(desk.redeem(old.token), isNull);
      final cancelled = desk.create();
      desk.cancel(cancelled.id);
      expect(desk.redeem(cancelled.token), isNull);
      desk.close();
    });
  });
}
