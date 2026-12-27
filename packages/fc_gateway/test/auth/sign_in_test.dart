import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/auth/client_store.dart';
import 'package:fc_gateway/src/auth/gateway_db.dart';
import 'package:fc_gateway/src/auth/sign_in.dart';
import 'package:fc_gateway/src/hermes/auth_routes.dart';
import 'package:fc_gateway/src/hermes/sign_in_page.dart';
import 'package:test/test.dart';

void main() {
  late ManualClock clock;
  late ClientStore clients;
  late SignInBroker broker;
  const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';

  setUp(() {
    clock = ManualClock(DateTime.utc(2027));
    clients = ClientStore(GatewayDb.memory(), clock: clock);
    broker = SignInBroker(clients, clock: clock);
  });

  tearDown(() {
    broker.close();
    return clients.close();
  });

  String begin({
    String address = '192.168.1.7',
    String state = 'st at&e',
    bool isLocal = false,
  }) => broker.begin(
    isLocal: isLocal,
    challenge: SignInBroker.challengeOf(verifier),
    redirectUri: Uri.parse('http://127.0.0.1:5000/callback?keep=1'),
    state: state,
    address: address,
    browser: 'Chrome on macOS',
  );

  String numberOn(String page) => (broker.stepOf(page) as SignInWaiting).code;

  test('the challenge is that of RFC 7636', () {
    expect(
      SignInBroker.challengeOf(verifier),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
  });

  test('the owner picks the number, the program gets its tokens', () async {
    final page = begin();
    final request = broker.waiting.single;
    expect(request.choices.toSet(), hasLength(3));
    expect(request.choices, contains(numberOn(page)));
    expect(request.address, '192.168.1.7');

    final next = broker.next(page);
    expect(broker.approve(request.id, choice: numberOn(page)), isTrue);
    final done = await next as SignInFinished;
    expect(done.isApproved, isTrue);
    expect(broker.waiting, isEmpty);
    final query = done.location.queryParameters;
    expect(done.location.host, '127.0.0.1');
    expect(query['keep'], '1');
    expect(query['state'], 'st at&e');

    final login = broker.redeem(code: query['code']!, verifier: verifier)!;
    expect(login.client.label, 'Chrome on macOS');
    expect(login.client.canApprove, isTrue);
    expect(login.client.canAdminister, isFalse);
    expect(login.client.address, '192.168.1.7');
    expect(broker.redeem(code: query['code']!, verifier: verifier), isNull);
  });

  test('a wrong number refuses the request for good', () {
    final page = begin();
    final request = broker.waiting.single;
    final right = numberOn(page);
    final wrong = request.choices.firstWhere((c) => c != right);
    expect(broker.approve(request.id, choice: wrong), isFalse);
    expect(broker.approve(request.id, choice: right), isFalse);
    final step = broker.stepOf(page) as SignInFinished;
    expect(step.isApproved, isFalse);
    expect(step.location.queryParameters, {
      'keep': '1',
      'error': 'access_denied',
      'state': 'st at&e',
    });
  });

  test('a code is worth nothing without the verifier', () {
    final page = begin();
    broker.approve(broker.waiting.single.id, choice: numberOn(page));
    final code = (broker.stepOf(
      page,
    ) as SignInFinished).location.queryParameters['code']!;
    expect(broker.redeem(code: code, verifier: 'guess'), isNull);
    expect(broker.redeem(code: code, verifier: verifier), isNull);
    expect(clients.clients, isEmpty);
  });

  test('codes and requests expire', () {
    final page = begin();
    broker.approve(broker.waiting.single.id, choice: numberOn(page));
    final code = (broker.stepOf(
      page,
    ) as SignInFinished).location.queryParameters['code']!;
    clock.advance(SignInBroker.codeLifetime + const Duration(seconds: 1));
    expect(broker.redeem(code: code, verifier: verifier), isNull);

    final second = begin();
    final id = broker.waiting.single.id;
    final number = numberOn(second);
    clock.advance(SignInBroker.requestLifetime + const Duration(seconds: 1));
    expect(broker.stepOf(second), isA<SignInGone>());
    expect(broker.approve(id, choice: number), isFalse);
    expect(broker.waiting, isEmpty);
  });

  test('waiting answers after a while even without a decision', () async {
    final page = begin();
    expect(
      await broker.next(page, patience: const Duration(milliseconds: 10)),
      isA<SignInWaiting>(),
    );
    expect(await broker.next('nothing'), isA<SignInGone>());
  });

  test('nobody can flood the owner with requests', () {
    for (var i = 0; i < 3; i++) {
      begin();
    }
    expect(begin, throwsA(isA<SignInRefused>()));
    for (var i = 0; i < 5; i++) {
      begin(address: 'other $i');
    }
    expect(
      () => begin(address: 'one more'),
      throwsA(isA<SignInRefused>().having((e) => e.status, 'status', 503)),
    );
    // Neither can they keep out programs on this phone.
    for (var i = 0; i < 3; i++) {
      begin(address: '127.0.0.${1 + i}', isLocal: true);
    }
    expect(() => begin(isLocal: true), throwsA(isA<SignInRefused>()));
  });

  test('a refusal is not answered with the next request', () {
    for (var i = 0; i < 3; i++) {
      begin();
      broker.deny(broker.waiting.single.id);
    }
    expect(begin, throwsA(isA<SignInRefused>()));
    clock.advance(const Duration(minutes: 5, seconds: 1));
    begin();
    expect(broker.waiting, hasLength(1));
  });

  test('who was let in can sign in again', () {
    for (var i = 0; i < 5; i++) {
      final page = begin();
      broker.approve(broker.waiting.single.id, choice: numberOn(page));
    }
    begin();
  });

  test('tells the app when the list changes', () async {
    var changes = 0;
    broker.changes.listen((_) => changes++);
    final page = begin();
    await pumpEventQueue();
    expect(changes, 1);
    broker.approve(broker.waiting.single.id, choice: numberOn(page));
    await pumpEventQueue();
    expect(changes, 2);
  });

  test('the code goes only to a program on the machine of the browser', () {
    for (final good in {
      'http://127.0.0.1:5000/callback': 'http://127.0.0.1:5000/callback',
      'http://127.0.0.1:5000': 'http://127.0.0.1:5000/',
      'http://127.0.0.1/x?a=b': 'http://127.0.0.1/x?a=b',
      'http://[::1]:5000/cb': 'http://[::1]:5000/cb',
    }.entries) {
      expect('${checkLoopbackRedirect(good.key)}', good.value);
    }
    for (final bad in [
      '',
      'http://localhost:5000/cb',
      'https://127.0.0.1:5000/cb',
      'http://evil.example/cb',
      'http://127.0.0.1.evil.example/cb',
      'http://127.0.0.1@evil.example/cb',
      'http://evil@127.0.0.1/cb',
      'http://evil.example#@127.0.0.1/',
      r'http://evil.example\@127.0.0.1/',
      'http://127.0.0.1:5000/cb#fragment',
      'http://127.1:5000/cb',
      'http://127.0.0.2:5000/cb',
      'http://127.0.0.1:05000/cb',
      'http://127.0.0.1:/cb',
      'HTTP://127.0.0.1 :5000/cb',
      'http://127.0.0.1:5000/c b',
      'http://127.0.0.1:5000/c\nb',
      'http://127.0.0.1:5000/é',
      'hermes://callback',
      '//127.0.0.1/cb',
      'http://127.0.0.1/${'x' * 3000}',
    ]) {
      expect(
        () => checkLoopbackRedirect(bad),
        throwsFormatException,
        reason: bad,
      );
    }
  });

  test('names the browser', () {
    expect(
      describeBrowser(
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
        const Phrases(),
      ),
      'Chrome on macOS',
    );
    expect(
      describeBrowser(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, '
        'like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0',
        const Phrases(),
      ),
      'Edge on Windows',
    );
    expect(
      describeBrowser(
        'Mozilla/5.0 (iPhone; CPU iPhone OS 26_2 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 Mobile/15E148 '
        'Safari/604.1',
        const Phrases(),
      ),
      'Safari on iPhone',
    );
    expect(describeBrowser('curl/8', const Phrases()), '');
    expect(describeBrowser(null, const Phrases()), '');
  });
}
