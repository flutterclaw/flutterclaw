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

  testWidgets('another model can answer at once', (tester) async {
    await open(
      tester,
      failure(
        FailureKind.rateLimited,
        retryAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    expect(find.text('Try again'), findsNothing);
    await tap(tester, 'Choose another model');
    await tap(tester, 'Claude Haiku 5.5');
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
    await tap(tester, 'Summarize and go on');
    expect(chat.calls, containsAllInOrder(['compact', 'goOn']));
    expect(chat.calls, isNot(contains('regenerate')));
  });
}
