import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late TestApp app;
  late FakeChat chat;

  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon')..scripts = const [];
  });

  Future<void> open(WidgetTester tester, ChatFailure failure) async {
    breakAccount(app, failure.kind);
    chat.add(failure);
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('an account is connected, and the agent answers', (tester) async {
    await open(tester, failure(FailureKind.noAccount));
    expect(find.text('Try again'), findsNothing);
    await tap(tester, 'Connect an account');
    expect(app.navigator.place.covers.single, const AddAccountCover());
    app.navigator.uncover();
    await tester.pumpAndSettle();
    await tap(tester, 'Try again');
    expect(chat.calls, contains('regenerate'));
  });

  testWidgets('opens the page where credit is sold', (tester) async {
    await open(tester, failure(FailureKind.noCredit));
    await tap(tester, 'Open billing');
    expect(app.outside.calls, ['browse https://anthropic.com/billing']);
    await tap(tester, 'Try again');
    expect(chat.calls, contains('regenerate'));
  });

  testWidgets('what was repaired is known when the chat is opened again', (
    tester,
  ) async {
    await open(tester, failure(FailureKind.noCredit));
    await tap(tester, 'Open billing');
    app.navigator.go(Destination.chats, const []);
    await tester.pumpAndSettle();
    app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]);
    await tester.pumpAndSettle();
    final again = tester.getCenter(find.text('Try again'));
    final billing = tester.getCenter(find.text('Open billing'));
    // The first thing to do is the last button.
    expect((again - billing).direction.abs(), lessThan(3));
    await tap(tester, 'Try again');
    expect(chat.calls, contains('regenerate'));
  });

  testWidgets('an account that was repaired in the settings is enough', (
    tester,
  ) async {
    await open(tester, failure(FailureKind.accountRefused));
    expect(find.text('Try again'), findsNothing);
    app.thisPhone.accounts.all.value = [
      accountNamed('anthropic', 'Anthropic', isConnected: true, keyEnd: '1234'),
    ];
    await tester.pumpAndSettle();
    await tap(tester, 'Try again');
    expect(chat.calls, contains('regenerate'));
  });

  testWidgets('says in the words of the machine what it was', (tester) async {
    await open(tester, failure(FailureKind.timeout));
    expect(find.textContaining('HTTP 500'), findsNothing);
    await tap(tester, 'Details');
    expect(find.text('HTTP 500: internal error'), findsOneWidget);
  });

  testWidgets('another model can answer at once', (tester) async {
    await open(
      tester,
      failure(
        FailureKind.rateLimited,
        retryAt: app.now.add(const Duration(seconds: 90)),
      ),
    );
    expect(find.text('Try again'), findsNothing);
    await tap(tester, 'Choose another model');
    // What failed is above what can take its place, and the lists are asked for
    // again: one of them may be what was wrong.
    expect(find.text(shownWords.pickModelInUse), findsOneWidget);
    expect(find.text(shownWords.pickModelOthers), findsOneWidget);
    expect(app.machine.models.asked, 1);
    await tap(tester, 'Claude Haiku 5.5');
    await tap(tester, 'Try again');
    expect(chat.calls, contains('regenerate'));
  });

  testWidgets('a limit of hours says its end and can be tried before', (
    tester,
  ) async {
    await open(
      tester,
      failure(
        FailureKind.rateLimited,
        retryAt: app.now.add(const Duration(hours: 3)),
      ),
    );
    expect(find.textContaining('It lasts until'), findsOneWidget);
    expect(find.textContaining('You can try again in'), findsNothing);
    await tap(tester, 'Try again');
    expect(chat.calls, contains('regenerate'));
  });

  testWidgets('goes on after something was done already', (tester) async {
    await open(tester, failure(FailureKind.timeout, canContinue: true));
    await tap(tester, 'Continue');
    expect(chat.calls, contains('goOn'));
    expect(chat.calls, isNot(contains('regenerate')));
  });

  testWidgets('asks to go on where the machine does not do it itself', (
    tester,
  ) async {
    await open(tester, failure(FailureKind.overloaded, canRetry: false));
    await tap(tester, 'Continue');
    expect(chat.calls, isNot(contains('goOn')));
    expect(chat.calls, isNot(contains('regenerate')));
    expect(chat.items.whereType<UserMessage>().last.text, 'Continue.');
  });

  testWidgets('a summary does nothing twice either', (tester) async {
    await open(tester, failure(FailureKind.tooLong, canContinue: true));
    await tap(tester, 'Summarize and continue');
    expect(chat.calls, containsAllInOrder(['compact', 'goOn']));
    expect(chat.calls, isNot(contains('regenerate')));
  });
}
