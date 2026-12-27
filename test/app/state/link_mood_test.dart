import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/link_mood.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

void main() {
  late FakeMachine mac;
  late TestApp app;
  late Live<LinkMood> mood;

  /// Follows the machine [id] in the fake time of [tester].
  void follow(WidgetTester tester, String id) {
    final container = ProviderContainer(overrides: app.services.overrides);
    addTearDown(container.dispose);
    mood = container.listen(linkMoodProvider(id), (_, _) {}).read();
  }

  setUp(() {
    mac = FakeMachine(id: 'mac');
    app = TestApp(others: [mac]);
  });

  testWidgets('a full phone answers nobody until there is space', (
    tester,
  ) async {
    follow(tester, 'phone');
    final data = app.thisPhone.storage.data;
    expect(mood.value, LinkMood.fine);
    data.value = const DataState(isFull: true);
    await tester.pump();
    expect(mood.value, LinkMood.blocked);
    data.value = const DataState();
    await tester.pump();
    expect(mood.value, LinkMood.fine);
  });

  testWidgets('a short interruption is not mentioned', (tester) async {
    follow(tester, 'mac');
    expect(mood.value, LinkMood.fine);
    mac.link.value = const LinkConnecting();
    await tester.pump(const Duration(milliseconds: 1900));
    expect(mood.value, LinkMood.fine);
    mac.link.value = const LinkUp();
    await tester.pump(const Duration(seconds: 20));
    expect(mood.value, LinkMood.fine);
  });

  testWidgets('a longer one is, and the longer the clearer', (tester) async {
    follow(tester, 'mac');
    mac.link.value = const LinkConnecting();
    await tester.pump(const Duration(seconds: 2));
    expect(mood.value, LinkMood.brief);
    // Attempts in between do not start the time again.
    mac.link.value = LinkWaiting(
      trouble: const Trouble(TroubleKind.unreachable),
      retryAt: DateTime(2026),
    );
    await tester.pump(const Duration(seconds: 4));
    mac.link.value = const LinkConnecting();
    await tester.pump(const Duration(seconds: 4));
    expect(mood.value, LinkMood.gone);
    mac.link.value = const LinkUp();
    await tester.pump();
    expect(mood.value, LinkMood.fine);
  });

  testWidgets('no network is known at once', (tester) async {
    follow(tester, 'mac');
    mac.link.value = const LinkNoNetwork();
    await tester.pump();
    expect(mood.value, LinkMood.offline);
    // It is back: the connection gets its two seconds.
    mac.link.value = const LinkConnecting();
    await tester.pump();
    expect(mood.value, LinkMood.fine);
    await tester.pump(const Duration(seconds: 2));
    expect(mood.value, LinkMood.brief);
    mac.link.value = const LinkUp();
    await tester.pump();
  });

  testWidgets('blocked until the user has done something', (tester) async {
    follow(tester, 'mac');
    mac.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
    await tester.pump();
    expect(mood.value, LinkMood.blocked);
    mac.link.value = const LinkConnecting();
    await tester.pump();
    expect(mood.value, LinkMood.brief);
    mac.link.value = const LinkUp();
    await tester.pump();
    expect(mood.value, LinkMood.fine);
  });

  testWidgets('this phone moves in, breaks and gets ready', (tester) async {
    app.thisPhone.state.value = const PhoneStarting();
    follow(tester, 'phone');
    await tester.pump(const Duration(seconds: 1));
    expect(mood.value, LinkMood.fine);
    app.thisPhone.state.value = const PhoneMovingIn(0.2);
    await tester.pump();
    expect(mood.value, LinkMood.gone);
    app.thisPhone.state.value = const PhoneBroken('disk I/O error');
    await tester.pump();
    expect(mood.value, LinkMood.blocked);
    app.thisPhone.state.value = const PhoneReady();
    await tester.pump();
    expect(mood.value, LinkMood.fine);
  });

  testWidgets('nothing runs on after the last listener', (tester) async {
    final container = ProviderContainer(overrides: app.services.overrides);
    final listener = container.listen(linkMoodProvider('mac'), (_, _) {});
    mac.link.value = const LinkConnecting();
    await tester.pump();
    listener.close();
    await tester.pump();
    container.dispose();
    // The test fails if a timer is left.
  });
}
