import 'package:fc_design/fc_design.dart';
import 'package:fc_runtime/fc_runtime.dart' show connectorsWith;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/services/connect_waiting.dart';

import '../accounts/accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([ServicesSpot()]),
  ],
);

Place _one(String name) => Place(
  covers: [
    SettingsCover([const ServicesSpot(), ServiceSpot(name)]),
  ],
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(finder.first);
  // A spinner never settles.
  await _wait(tester);
}

Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).first, text);
  await tester.pumpAndSettle();
}

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  testWidgets('a service is connected with one button', (tester) async {
    final app = TestApp()..fillWithSamples();
    final services = app.thisPhone.services;
    await app.pump(tester, at: _list, look: tall);
    await _search(tester, 'todoist');
    await _tap(tester, find.text('Todoist'));
    expect(find.text(words.connectorTitle('Todoist')), findsOneWidget);
    expect(find.text(words.connectorSignInText('Todoist')), findsOneWidget);
    await _tap(tester, find.text(words.connectorSignIn));
    expect(app.thisPhone.calls, contains('sign in at todoist'));
    services.showPage();
    await _wait(tester);
    expect(find.text(words.accountsFinishInBrowser), findsOneWidget);
    await _tap(tester, find.text(words.accountsOpenAgain));
    expect(app.thisPhone.calls, contains('open page of todoist'));
    services.endSignIn();
    await tester.pumpAndSettle();
    expect(find.text(words.connectorDone('Todoist')), findsOneWidget);
    await _tap(tester, find.text(words.appDone));
    await tester.pumpAndSettle();
    expect(find.text(words.connectorDone('Todoist')), findsNothing);
    // It is with the others now, and is offered no more.
    expect(find.text('Todoist'), findsOneWidget);
    expect(find.textContaining(words.servicesReady(7)), findsOneWidget);
  });

  testWidgets('what it is good for is one tap away', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _list, look: tall);
    await _tap(tester, find.text('Todoist'));
    await _tap(tester, find.text(words.connectorSignIn));
    app.thisPhone.services
      ..showPage()
      ..endSignIn();
    await tester.pumpAndSettle();
    await _tap(tester, find.text(words.connectorTry));
    expect(app.navigator.place.destination, Destination.chats);
    expect(app.navigator.place.covers, isEmpty);
    expect(
      app.navigator.place.trailOf(Destination.chats).single,
      isA<ChatSpot>(),
    );
  });

  testWidgets('it is tried with an agent of this phone', (tester) async {
    final app = TestApp()..fillWithSamples();
    app.preferences.lastAgent.value = 'studio/default';
    await app.pump(tester, at: _list, look: tall);
    await _tap(tester, find.text('Todoist'));
    await _tap(tester, find.text(words.connectorSignIn));
    app.thisPhone.services
      ..showPage()
      ..endSignIn();
    await tester.pumpAndSettle();
    await _tap(tester, find.text(words.connectorTry));
    final spot =
        app.navigator.place.trailOf(Destination.chats).single as ChatSpot;
    expect(spot.chat.machineId, phoneMachineId);
  });

  testWidgets(
    'a service that does not work after all is not called connected',
    (tester) async {
      for (final (state, text) in [
        (McpConnectionState.needsLogin, words.connectorNoAccess('Todoist')),
        (McpConnectionState.failed, words.connectorSilent('Todoist')),
      ]) {
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: _list, look: tall);
        await _tap(tester, find.text('Todoist'));
        await _tap(tester, find.text(words.connectorSignIn));
        app.thisPhone.services
          ..showPage()
          ..endSignIn(null, state);
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget);
        expect(find.text(words.connectorTry), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets('to cancel or to close the sheet gives the sign-in up', (
    tester,
  ) async {
    for (final isClosed in [true, false]) {
      final app = TestApp()..fillWithSamples();
      await app.pump(tester, at: _list, look: tall);
      await _tap(tester, find.text('Todoist'));
      await _tap(tester, find.text(words.connectorSignIn));
      app.thisPhone.services.showPage();
      await _wait(tester);
      if (isClosed) {
        Navigator.of(tester.element(find.byType(ConnectWaiting))).pop();
      } else {
        await tester.tap(find.text(words.appCancel));
      }
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, contains('sign-in is over'));
      expect(
        find.text(words.connectorSignIn),
        isClosed ? findsNothing : findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a sign-in that did not work says why and can be tried again', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _list, look: tall);
    await _tap(tester, find.text('Todoist'));
    for (final (problem, text) in [
      (SignInProblem.declined, words.connectorDeclined('Todoist')),
      (SignInProblem.ended, words.connectorTooLong),
    ]) {
      await _tap(tester, find.text(words.connectorSignIn));
      app.thisPhone.services
        ..showPage()
        ..endSignIn(Trouble(TroubleKind.rejected, reason: problem.name));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
    }
    // One that only takes a key asks for it.
    await _tap(tester, find.text(words.connectorSignIn));
    app.thisPhone.services.endSignIn(
      Trouble(TroubleKind.unsupported, reason: SignInProblem.notOffered.name),
    );
    await tester.pumpAndSettle();
    expect(find.text(words.connectorNotOffered('Todoist')), findsOneWidget);
    expect(find.text(words.servicesKey), findsOneWidget);
  });

  testWidgets('the browser that does not come back is helped', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _list, look: tall);
    await _tap(tester, find.text('Todoist'));
    await _tap(tester, find.text(words.connectorSignIn));
    app.thisPhone.services.showPage();
    await _wait(tester);
    await _tap(tester, find.text(words.connectorStuck));
    await tester.enterText(
      find.byType(EditableText).last,
      'http://127.0.0.1:1234/callback?code=abc&state=xyz',
    );
    await _wait(tester);
    await _tap(tester, find.text(words.accountsContinue));
    expect(
      app.thisPhone.calls,
      contains(
        'sign-in-todoist ended at '
        'http://127.0.0.1:1234/callback?code=abc&state=xyz',
      ),
    );
  });

  testWidgets('a service with a key leads to the page that makes it', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _list, look: tall);
    await _search(tester, 'github');
    await _tap(tester, find.text('GitHub'));
    await _tap(tester, find.text(words.connectorKeyPage));
    expect(app.outside.calls.single, startsWith('browse https://github.com/'));
    await tester.enterText(find.byType(EditableText).last, ' secret-1 ');
    await _wait(tester);
    await _tap(tester, find.text(words.servicesConnect));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('save github'));
    expect(find.text(words.connectorDone('GitHub')), findsOneWidget);
  });

  group('another account', () {
    Future<TestApp> named(
      WidgetTester tester,
      List<McpServer> services,
      String name,
    ) async {
      final app = TestApp();
      app.thisPhone.services.all.value = services;
      await app.pump(tester, at: _one(services.first.name), look: tall);
      await _tap(tester, find.text(words.connectorAnother));
      await tester.enterText(find.byType(EditableText).last, name);
      await _tap(tester, find.text(words.appAdd));
      await tester.pumpAndSettle();
      return app;
    }

    McpServer notion([String? account]) => McpServer(
      name: account == null ? 'notion' : 'notion-${account.toLowerCase()}',
      title: account == null ? 'Notion' : 'Notion ($account)',
      url: Connector.find('notion')!.url,
      signIn: McpSignIn.active,
      state: McpConnectionState.ready,
    );

    testWidgets('is a service of its own', (tester) async {
      final app = await named(tester, [notion()], ' Work ');
      expect(find.text(words.connectorTitle('Notion (Work)')), findsOneWidget);
      expect(find.text(words.connectorAnotherBrowser), findsOneWidget);
      await tester.shoot('services/another account');
      await _tap(tester, find.text(words.connectorSignIn));
      app.thisPhone.services
        ..showPage()
        ..endSignIn();
      await tester.pumpAndSettle();
      expect(find.text(words.connectorDone('Notion (Work)')), findsOneWidget);
      expect(
        [
          for (final service in app.thisPhone.services.all.value)
            (service.name, service.title, service.url),
        ],
        [
          ('notion', 'Notion', notion().url),
          ('notion-work', 'Notion (Work)', notion().url),
        ],
      );
    });

    testWidgets('can be told from all others', (tester) async {
      final app = await named(
        tester,
        // From the page of the second one.
        [notion('Work'), notion()],
        'Work',
      );
      expect(
        find.text(words.connectorTitle('Notion (Work 2)')),
        findsOneWidget,
      );
      await _tap(tester, find.text(words.connectorSignIn));
      expect(app.thisPhone.calls, contains('sign in at notion-work-2'));
    });

    testWidgets('has a name in any writing, and a short one', (tester) async {
      final app = await named(tester, [notion()], '仕事' * 30);
      await _tap(tester, find.text(words.connectorSignIn));
      expect(app.thisPhone.calls, contains('sign in at notion-2'));
      app.thisPhone.services
        ..showPage()
        ..endSignIn();
      await tester.pumpAndSettle();
      final title = app.thisPhone.services.all.value.last.title!;
      expect(title, startsWith('Notion (仕事'));
      // The runtime keeps no more.
      expect(title.length, lessThanOrEqualTo(60));
      expect(title, endsWith(')'));
    });

    testWidgets('can have a key instead', (tester) async {
      final github = Connector.find('github')!;
      final app = await named(tester, [
        github.server.copyWith(
          hasCredential: true,
          state: McpConnectionState.ready,
        ),
      ], 'Work');
      expect(find.text(words.connectorAnotherBrowser), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, 'secret-2');
      await _wait(tester);
      await _tap(tester, find.text(words.servicesConnect));
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, contains('save github-work'));
    });

    testWidgets('is not offered where nobody signs in', (tester) async {
      final app = TestApp();
      app.thisPhone.services.all.value = [
        Connector.find('trivago')!.server
            .copyWith(state: McpConnectionState.ready),
      ];
      await app.pump(tester, at: _one('trivago'), look: tall);
      expect(find.text(words.servicesEdit), findsOneWidget);
      expect(find.text(words.connectorAnother), findsNothing);
    });
  });

  testWidgets('one that is open to anybody needs nothing', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _list, look: tall);
    await _search(tester, 'trivago');
    await _tap(tester, find.text('trivago').last);
    expect(find.text(words.connectorOpenText), findsOneWidget);
    await _tap(tester, find.text(words.servicesConnect));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('save trivago'));
    expect(find.text(words.connectorDone('trivago')), findsOneWidget);
  });

  testWidgets('what the phone has by itself is found as well', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _list, look: tall);
    for (final (typed, found) in [
      ('gmail', words.emailTitle),
      ('google calendar', words.connectorCalendar),
      ('telegram', words.channelsTitle),
      ('hotels', 'trivago'),
    ]) {
      await _search(tester, typed);
      expect(find.text(found), findsWidgets, reason: typed);
      expect(find.text(words.connectorNone), findsNothing, reason: typed);
    }
    await _search(tester, 'nothing like it');
    expect(find.text(words.connectorNone), findsOneWidget);
    expect(find.text('Zapier'), findsOneWidget);
    await _tap(tester, find.text(words.connectorOwn));
    expect(find.text(words.servicesAddress), findsOneWidget);
  });

  testWidgets('a sign-in that has ended is renewed from its page', (
    tester,
  ) async {
    final app = TestApp();
    app.thisPhone.services.all.value = [
      Connector.find('notion')!.server.copyWith(
        state: McpConnectionState.needsLogin,
        signIn: McpSignIn.ended,
      ),
    ];
    await app.pump(tester, at: _one('notion'), look: tall);
    expect(find.text(words.connectorEnded('Notion')), findsOneWidget);
    expect(find.text(words.servicesEnterKey), findsNothing);
    await _tap(
      tester,
      find.widgetWithText(FcButton, words.connectorSignInAgain),
    );
    expect(app.thisPhone.calls, contains('sign in at notion'));
    app.thisPhone.services
      ..showPage()
      ..endSignIn();
    await tester.pumpAndSettle();
    await _tap(tester, find.text(words.appDone));
    await tester.pumpAndSettle();
    expect(find.text(words.connectorSignedIn), findsOneWidget);
    // And it can be given back.
    await _tap(tester, find.text(words.connectorSignOut));
    await tester.pumpAndSettle();
    await _tap(tester, find.text(words.connectorSignOut).last);
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('remove credential notion'));
    expect(find.text(words.connectorWants('Notion')), findsOneWidget);
  });

  testWidgets('an agent that connects a service brings the page along', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    final services = app.thisPhone.services;
    await app.pump(tester, look: AppLooks.material);
    final signIn = FakeServices.signInAt(Connector.find('canva')!.server);
    services.asked.value = signIn;
    await _wait(tester);
    expect(find.byType(ConnectWaiting), findsOneWidget);
    expect(app.thisPhone.calls, contains('open page of canva'));
    // The user is done in the browser.
    services.asked.value = null;
    await tester.pumpAndSettle();
    expect(find.byType(ConnectWaiting), findsNothing);
    expect(app.thisPhone.calls, isNot(contains('cancel ${signIn.id}')));
    // The next time they change their mind.
    services.asked.value = signIn;
    await _wait(tester);
    await tester.tap(find.text(words.appCancel));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('cancel ${signIn.id}'));
  });

  group('a service where the app is registered', () {
    setUp(
      () => connectors = connectorsWith(const {
        'github': 'id-1',
        'dropbox': 'key-1',
      }),
    );
    tearDown(() => connectors = connectorsWith(const {}));

    Future<TestApp> waiting(WidgetTester tester, [FcLook? look]) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(
        tester,
        at: _list,
        look: look ?? tall,
        picture: look != null,
      );
      await _search(tester, 'github');
      await _tap(tester, find.text('GitHub').last);
      await _tap(tester, find.text(words.connectorSignIn));
      app.thisPhone.services.showPage(code: 'WDJB-MJHT');
      await _wait(tester);
      return app;
    }

    testWidgets('shows its code before the page opens', (tester) async {
      final app = await waiting(tester);
      expect(find.text(words.connectorCodeTitle('GitHub')), findsOneWidget);
      expect(find.text('WDJB-MJHT'), findsOneWidget);
      expect(find.text(words.connectorStuck), findsNothing);
      expect(app.thisPhone.calls, isNot(contains('open page of github')));
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await _tap(tester, find.text(words.connectorCodeOpen('GitHub')));
      expect(copied, 'WDJB-MJHT');
      expect(app.thisPhone.calls, contains('open page of github'));
      app.thisPhone.services.endSignIn();
      await tester.pumpAndSettle();
      expect(find.text(words.connectorDone('GitHub')), findsOneWidget);
    });

    testWidgets('takes a key from who cannot sign in', (tester) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(tester, at: _list, look: tall);
      await _search(tester, 'github');
      await _tap(tester, find.text('GitHub'));
      expect(find.text(words.servicesKey), findsNothing);
      await _tap(tester, find.text(words.accountsKeyInstead));
      expect(find.text(words.connectorKeyPage), findsOneWidget);
      expect(find.text(words.servicesKey), findsOneWidget);
    });

    testWidgets('is offered only then', (tester) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(tester, at: _list, look: tall);
      await _search(tester, 'dropbox');
      expect(find.text('Dropbox'), findsOneWidget);
      expect(find.text(words.connectorDropboxAbout), findsOneWidget);
      await _tap(tester, find.text('Dropbox'));
      expect(find.text(words.connectorSignIn), findsOneWidget);
      expect(find.text(words.accountsKeyInstead), findsNothing);
      await tester.pumpWidget(const SizedBox());

      connectors = connectorsWith(const {});
      final other = TestApp()..fillWithSamples();
      await other.pump(tester, at: _list, look: tall);
      await _search(tester, 'dropbox');
      expect(find.text('Dropbox'), findsNothing);
    });

    testWidgets('an agent that wants it lets the user see the code', (
      tester,
    ) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(tester, look: AppLooks.material);
      app.thisPhone.services.asked.value = FakeServices.signInAt(
        Connector.find('github')!.server,
        code: 'WDJB-MJHT',
      );
      await _wait(tester);
      expect(find.text('WDJB-MJHT'), findsOneWidget);
      expect(app.thisPhone.calls, isNot(contains('open page of github')));
      await _tap(tester, find.text(words.connectorCodeOpen('GitHub')));
      expect(app.thisPhone.calls, contains('open page of github'));
    });

    for (final look in _small) {
      testWidgets('pictures of a code ${look.name}', (tester) async {
        await waiting(tester, look);
        expect(tester.takeException(), isNull);
        await tester.shoot('services/connect code ${look.name}');
      });
    }
  });

  for (final look in _small) {
    testWidgets('pictures ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(tester, at: _list, look: look, picture: true);
      await _search(tester, 'todoist');
      await _tap(tester, find.text('Todoist').last);
      await tester.shoot('services/connect ${look.name}');
      await _tap(tester, find.text(words.connectorSignIn));
      app.thisPhone.services.showPage();
      await _wait(tester);
      expect(tester.takeException(), isNull);
      await tester.shoot('services/connect waiting ${look.name}');
      app.thisPhone.services.endSignIn();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('services/connect done ${look.name}');
    });

    testWidgets('pictures of a key ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(tester, at: _list, look: look, picture: true);
      await _search(tester, 'github');
      await _tap(tester, find.text('GitHub').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('services/connect key ${look.name}');
    });
  }
}
