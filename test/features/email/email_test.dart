import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../accounts/accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([EmailSpot()]),
  ],
);

Place _one(String id) => Place(
  covers: [
    SettingsCover([const EmailSpot(), EmailAccountSpot(id)]),
  ],
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is FcFieldRow && widget.label == label,
);

Future<void> _type(WidgetTester tester, String label, String text) async {
  final field = find.descendant(
    of: _field(label),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Finder get _connect => find.widgetWithText(FcButton, words.emailConnect);

bool _canConnect(WidgetTester tester) =>
    tester.widget<FcButton>(_connect).onPressed != null;

Future<TestApp> _adding(WidgetTester tester) async {
  final app = TestApp();
  await app.pump(tester, at: _list, look: tall);
  await _tap(tester, find.text(words.emailAdd));
  return app;
}

void main() {
  testWidgets('each account says how it is doing', (tester) async {
    await (TestApp()..fillWithSamples()).pump(tester, at: _list, look: tall);
    expect(find.text('ana@gmail.com'), findsOneWidget);
    expect(find.textContaining(words.emailReady), findsOneWidget);
    expect(find.textContaining(words.emailFailed), findsOneWidget);
  });

  testWidgets('Gmail needs a password for apps, and says where', (
    tester,
  ) async {
    final app = await _adding(tester);
    expect(_canConnect(tester), isFalse);
    await _type(tester, words.emailAddress, 'me@gmail.com');
    expect(find.textContaining('password for apps'), findsWidgets);
    expect(find.text(words.emailByHand), findsNothing);
    await _tap(tester, find.text(words.emailAppPasswordOpen));
    expect(
      app.outside.calls.single,
      startsWith('browse https://myaccount.google.com'),
    );
    await _type(tester, words.emailAppPassword, 'abcd efgh ijkl mnop');
    await _type(tester, words.emailName, 'Ana');
    await _tap(tester, _connect);
    final entered = app.thisPhone.mail.entered!;
    expect(entered.address, 'me@gmail.com');
    expect(entered.name, 'Ana');
    expect(entered.imap, isNull);
    expect(
      app.navigator.place.covers.single.trail.last,
      const EmailAccountSpot('me-gmail-com'),
    );
  });

  testWidgets('Gmail can be signed in to with Google, without typing', (
    tester,
  ) async {
    final app = TestApp();
    final mail = app.thisPhone.mail
      ..offersGoogle = true
      ..googleAddress = 'me@gmail.com';
    await app.pump(tester, at: _list, look: tall);
    await tester.tap(find.text('Add an email account').first);
    await tester.pumpAndSettle();
    await tester.shoot('email/add with google');

    await tester.tap(find.text('Sign in with Google'));
    await tester.pumpAndSettle();

    expect(mail.all.value.single.signsInWithGoogle, isTrue);
    expect(find.text('Sign in with Google again'), findsOneWidget);
    expect(find.text('Enter a new password'), findsNothing);
  });

  testWidgets('closing the page of Google changes nothing', (tester) async {
    final app = TestApp();
    app.thisPhone.mail.offersGoogle = true;
    await app.pump(tester, at: _list, look: tall);
    await tester.tap(find.text('Add an email account').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sign in with Google'));
    await tester.pumpAndSettle();

    expect(app.thisPhone.mail.all.value, isEmpty);
    expect(find.text('Sign in with Google'), findsOneWidget);
  });

  testWidgets('Microsoft and closed services are said, not tried', (
    tester,
  ) async {
    await _adding(tester);
    await _type(tester, words.emailAddress, 'me@outlook.com');
    expect(find.text(words.emailMicrosoft), findsOneWidget);
    expect(_field(words.emailPassword), findsNothing);
    expect(_canConnect(tester), isFalse);
    await _type(tester, words.emailAddress, 'me@proton.me');
    expect(find.text(words.emailClosed('Proton Mail')), findsOneWidget);
    expect(_canConnect(tester), isFalse);
  });

  testWidgets('a wrong password is said and what was typed stays', (
    tester,
  ) async {
    final app = await _adding(tester);
    await _type(tester, words.emailAddress, 'me@example.com');
    await _type(tester, words.emailPassword, 'test-password');
    app.thisPhone.mail.fault = const MailFault(
      MailProblem.signInRefused,
      says: 'No entry for test-password',
      host: 'imap.example.com',
    );
    await _tap(tester, _connect);
    expect(
      find.textContaining(words.emailFaultPassword('imap.example.com')),
      findsOneWidget,
    );
    expect(find.textContaining('No entry for …'), findsOneWidget);
    expect(find.text('me@example.com'), findsOneWidget);
    expect(app.thisPhone.mail.all.value, isEmpty);
  });

  testWidgets('servers nobody knows are entered by hand', (tester) async {
    final app = await _adding(tester);
    await _type(tester, words.emailAddress, 'me@example.com');
    await _type(tester, words.emailPassword, 'test-password');
    app.thisPhone.mail.fault = const MailFault(MailProblem.notFound);
    await _tap(tester, _connect);
    expect(find.text(words.emailFaultServers), findsOneWidget);
    expect(find.text('imap.example.com'), findsOneWidget);

    app.thisPhone.mail.fault = null;
    await _type(tester, words.emailOutgoing, 'not a server');
    expect(find.text(words.emailServerWrong), findsOneWidget);
    expect(_canConnect(tester), isFalse);
    await _type(tester, words.emailOutgoing, 'mail.example.com:587');
    await _tap(tester, _connect);
    final entered = app.thisPhone.mail.entered!;
    expect(entered.imap, MailServer.at('imap.example.com', 993));
    expect(entered.smtp, MailServer.at('mail.example.com', 587));
    expect(entered.user, isNull);
  });

  testWidgets('an account that lost its password gets a new one', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _one('ana-example-com'), look: tall);
    expect(
      find.textContaining(words.emailFaultPassword('imap.example.com')),
      findsOneWidget,
    );
    await _tap(tester, find.text(words.emailNewPassword));
    await tester.enterText(find.byType(EditableText), 'test-password');
    await _tap(tester, find.text(words.emailConnect));
    final entered = app.thisPhone.mail.entered!;
    expect(entered.imap?.host, 'imap.example.com');
    expect(find.text(words.emailPasswordStored), findsOneWidget);
    expect(find.textContaining(words.emailReady), findsOneWidget);
  });

  testWidgets('checking and removing', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _one('ana-gmail-com'), look: tall);
    await _tap(tester, find.text(words.emailCheck));
    expect(find.text(words.emailWorks), findsOneWidget);
    await _tap(tester, find.text(words.emailRemove));
    await _tap(tester, find.text(words.appRemove));
    expect(app.thisPhone.calls, contains('remove mail ana-gmail-com'));
    expect(app.navigator.place.covers.single.trail, [const EmailSpot()]);
  });
}
