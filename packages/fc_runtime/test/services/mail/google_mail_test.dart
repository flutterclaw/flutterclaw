import 'dart:convert';

import 'package:fc_mail/testing.dart';
import 'package:fc_runtime/src/services/mail/mail_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../tools/support/tool_fixture.dart';

void main() {
  late FakeMailServer server;
  late ToolFixture fixture;
  late List<Map<String, String>> asked;
  late http.Response Function(Map<String, String>) google;

  const client = '123-abc.apps.googleusercontent.com';

  String idToken(String email) =>
      'x.${base64Url.encode(utf8.encode('{"email":"$email","name":"Ana Paz"}'))}.y';

  http.Response ok(Map<String, Object> body) =>
      http.Response(jsonEncode(body), 200);

  setUp(() async {
    server = await FakeMailServer.start(tearDown: addTearDown);
    server
      ..users = {'me@gmail.com'}
      ..tokens = {'first', 'second'};
    asked = [];
    google = (fields) => fields['grant_type'] == 'authorization_code'
        ? ok({
            'access_token': 'first',
            'refresh_token': 'keep-me',
            'scope': 'openid email https://mail.google.com/',
            'id_token': idToken('me@gmail.com'),
          })
        : ok({'access_token': 'second', 'expires_in': 3600});
    fixture = ToolFixture.create(
      network: server.network,
      http: MockClient((request) async {
        final fields = Uri.splitQueryString(request.body);
        asked.add(fields);
        return google(fields);
      }),
    );
  });

  MailService mail() => fixture.kernel.mail;

  MailSignUp signUp() {
    final signIn = GoogleSignIn(client);
    final back = Uri.parse(
      '${signIn.scheme}:/oauth2redirect?code=the-code'
      '&state=${signIn.page.queryParameters['state']}',
    );
    return MailSignUp(google: signIn.grantOf(back));
  }

  test('an answer that was not asked for grants nothing', () {
    final signIn = GoogleSignIn(client);
    final forged = Uri.parse('${signIn.scheme}:/oauth2redirect?code=c&state=x');
    expect(signIn.grantOf(forged), isNull);
  });

  test('the account is added under the address Google names', () async {
    final account = await mail().connect(signUp());

    expect(account.address, 'me@gmail.com');
    expect(account.signsInWithGoogle, isTrue);
    expect(account.hasPassword, isTrue);
    expect(account.imap.host, 'imap.gmail.com');
    expect(asked.single['code'], 'the-code');
    expect(
      fixture.host.secrets.values[MailSettings.secretOf(account.id)],
      contains('keep-me'),
    );
    expect(
      '${fixture.kernel.config.value(MailSettings.section)}',
      isNot(contains('keep-me')),
    );
  });

  test(
    'the name of the sender comes from Google, until it is changed',
    () async {
      final account = await mail().connect(signUp());
      expect(account.name, 'Ana Paz');

      await mail().rename(account.id, 'Ana');
      expect((await mail().connect(signUp())).name, 'Ana');
    },
  );

  test('a later use signs in with a fresh token, asked for once', () async {
    final account = await mail().connect(signUp());

    await mail().check(account.id);
    await mail().check(account.id);

    expect(asked.map((fields) => fields['grant_type']), [
      'authorization_code',
      'refresh_token',
    ]);
  });

  test('a sign-in that was taken back is a fault of the account', () async {
    final account = await mail().connect(signUp());
    google = (_) => http.Response('{"error":"invalid_grant"}', 400);

    await expectLater(mail().check(account.id), throwsA(isA<RuntimeRefusal>()));

    expect(mail().accounts.single.fault?.problem, MailProblem.signInRefused);
  });

  test('nothing is stored when the mail was left unticked', () async {
    google = (_) => ok({
      'access_token': 'first',
      'refresh_token': 'keep-me',
      'scope': 'openid email',
      'id_token': idToken('me@gmail.com'),
    });

    await expectLater(mail().connect(signUp()), throwsA(isA<RuntimeRefusal>()));

    expect(mail().accounts, isEmpty);
  });
}
