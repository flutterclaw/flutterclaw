import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/services/service_names.dart';
import 'package:flutterclaw/features/services/service_page.dart';
import 'package:flutterclaw/features/services/variable_field.dart';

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

TestApp _app() => TestApp()..fillWithSamples();

McpServer _server(TestApp app, String name) =>
    app.thisPhone.services.all.value.firstWhere((s) => s.name == name);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text, int field) async {
  final fields = find.descendant(
    of: find.byType(FcFieldRow),
    matching: find.byType(EditableText),
  );
  await tester.enterText(fields.at(field), text);
  await tester.pumpAndSettle();
}

/// The bar of the other look belongs to the system, and has no button here.
const _tallMaterial = FcLook(DesignLanguage.material, size: Size(412, 2400));

Future<void> _openAdd(
  WidgetTester tester,
  TestApp app, {
  FcLook look = AppLooks.material,
}) async {
  await app.pump(tester, at: _list, look: look);
  // Below all that can be connected.
  await tester.enterText(find.byType(EditableText), 'something rare');
  await tester.pumpAndSettle();
  await _tap(tester, find.text(words.connectorOwn));
}

Finder get _connect => find.widgetWithText(FcButton, words.servicesConnect);

bool _canConnect(WidgetTester tester) =>
    tester.widget<FcButton>(_connect).onPressed != null;

void main() {
  test('names are made from what was typed or from the address', () {
    expect(serviceId('  Home Assistant! '), 'home-assistant');
    expect(serviceId('ñ'), '');
    expect(serviceId('a' * 90), hasLength(64));
    expect(nameFromHost('mcp.notion.example'), 'notion');
    expect(nameFromHost('192.168.1.20'), '');
    expect(nameFromHost('fd00::1'), '');
    expect(freeId('notion', {'notion', 'notion-2'}), 'notion-3');
    expect(serviceTitle('home-assistant'), 'Home assistant');
    expect(serviceToolTitle('mcp_my_notes_add_page', 'my-notes'), 'Add page');
    expect(serviceToolTitle('other', 'notion'), 'Other');
  });

  testWidgets('each service says how it is doing', (tester) async {
    await _app().pump(tester, at: _list, look: tall);
    expect(find.text('Notion'), findsOneWidget);
    expect(find.textContaining(words.servicesReady(14)), findsOneWidget);
    expect(find.textContaining(words.servicesNeedsKey), findsOneWidget);
  });

  testWidgets('one that is on is never called off', (tester) async {
    final app = _app();
    app.thisPhone.services.all.value = [
      _server(app, 'notion').copyWith(state: McpConnectionState.off),
    ];
    await app.pump(tester, at: _list, look: tall);
    expect(find.textContaining(words.servicesNotYet), findsOneWidget);
    expect(find.textContaining(words.servicesOff), findsNothing);
  });

  testWidgets('a service is added by its address and opened', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'https://ana:secret@example.com/mcp', 0);
    expect(find.text(words.servicesPassword), findsOneWidget);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'https://mcp.linear.example/mcp', 0);
    await tester.tap(_connect);
    await tester.tap(_connect, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(
      app.thisPhone.calls.where((call) => call == 'save linear'),
      hasLength(1),
    );
    expect(
      app.navigator.place.covers.single.trail.last,
      const ServiceSpot('linear'),
    );
    expect(_server(app, 'linear').hasCredential, isFalse);
  });

  testWidgets('one without encryption works, and that is said', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    await _type(tester, 'http://192.168.1.20:8000/mcp', 0);
    expect(find.text(words.servicesPlain), findsOneWidget);
    await _type(tester, 'http://mcp.linear.example/mcp', 0);
    expect(find.text(words.servicesPlain), findsNothing);
    expect(find.text(words.servicesNotPrivate), findsOneWidget);
    final field = find.widgetWithText(FcFieldRow, words.servicesAddress);
    expect(tester.widget<FcFieldRow>(field).error, isNull);
    await tester.shoot('services/not encrypted');
    await _tap(tester, _connect);
    expect('${_server(app, 'linear').url}', 'http://mcp.linear.example/mcp');
  });

  testWidgets('a name that is taken is not sent', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    await _type(tester, 'https://example.com/mcp', 0);
    await _type(tester, 'Notion', 1);
    expect(find.text(words.servicesNameTaken), findsOneWidget);
    expect(_canConnect(tester), isFalse);
  });

  testWidgets('a service that is refused keeps what was typed', (tester) async {
    final app = _app();
    await _openAdd(tester, app);
    await _type(tester, 'https://example.com/mcp', 0);
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.offline);
    await _tap(tester, _connect);
    expect(find.text(words.troubleOffline), findsOneWidget);
    expect(find.text('https://example.com/mcp'), findsOneWidget);
    expect(app.navigator.place.covers.single.trail, [const ServicesSpot()]);
  });

  Finder button(String label) => find.widgetWithText(FcButton, label);
  Finder field(String name) => find.descendant(
    of: find.widgetWithText(VariableField, name),
    matching: find.byType(EditableText),
  );

  testWidgets('a command says what will run before it does', (tester) async {
    final app = _app();
    await _openAdd(tester, app, look: _tallMaterial);
    await _type(tester, 'npx -y @a/server-github --token=abc', 0);
    expect(find.text(words.servicesRunFrom('npm')), findsOneWidget);
    expect(find.text(words.servicesRunNeeds('nodejs, npm')), findsOneWidget);
    expect(find.text(words.servicesLinux), findsOneWidget);
    await _tap(tester, button(words.phoneLinuxInstall));
    expect(app.linux.calls, ['install']);
    await tester.ensureVisible(button(words.servicesAllow));
    await tester.tap(button(words.servicesAllow));
    // It is still starting, which never comes to rest.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(app.thisPhone.calls, contains('allow github'));
    expect(app.thisPhone.services.values['github'], {'TOKEN': 'abc'});
    expect(_server(app, 'github').program!.arguments.last, r'--token=${TOKEN}');
  });

  testWidgets('the configuration of a page can have several', (tester) async {
    final app = _app();
    await _openAdd(tester, app, look: _tallMaterial);
    await _type(tester, '{"mcpServers": {"a": ', 0);
    expect(find.text(words.servicesUnreadable), findsOneWidget);
    await _type(tester, '''
{"mcpServers": {
  "one": {"url": "https://one.example/mcp", "headers": {"X-Team": "blue"}},
  "two": {"command": "docker", "args": ["run", "x"]},
  "three": {"url": "http://three.example/mcp"}
}}''', 0);
    expect(find.text(words.servicesContainer), findsOneWidget);
    // Only below the one that it is about.
    expect(find.text(words.servicesNotPrivate), findsOneWidget);
    await _tap(tester, button(words.servicesAllConnect(2)));
    expect(app.thisPhone.calls, ['save one', 'save three']);
    expect(_server(app, 'one').headers, {'x-team'});
  });

  testWidgets('a program from version 1 waits to be allowed', (tester) async {
    final app = _app();
    app.thisPhone.services.programState = McpConnectionState.ready;
    app.thisPhone.services.all.value = [
      const McpServer.program(
        name: 'files',
        program: McpProgram(command: 'npx', arguments: ['files']),
        state: McpConnectionState.needsConsent,
      ),
    ];
    await app.pump(tester, at: _one('files'), look: tall);
    expect(find.text(words.servicesConsent), findsOneWidget);
    expect(app.thisPhone.calls, isEmpty);
    await _tap(tester, button(words.servicesAllow));
    expect(app.thisPhone.calls, ['allow files']);
    expect(find.text(words.servicesConsent), findsNothing);
  });

  testWidgets('what a program wrote can be read', (tester) async {
    final app = _app();
    app.thisPhone.services.outputs['files'] = 'Error: no token';
    app.thisPhone.services.all.value = [
      const McpServer.program(
        name: 'files',
        program: McpProgram(command: 'npx', arguments: ['files']),
        state: McpConnectionState.failed,
      ),
    ];
    await app.pump(tester, at: _one('files'), look: tall);
    await _tap(tester, find.text(words.servicesOutput));
    expect(find.text('Error: no token'), findsOneWidget);
  });

  testWidgets('a sign-in that is not renewed can be replaced', (tester) async {
    final app = _app();
    McpServer mail(McpConnectionState state) => McpServer(
      name: 'mail',
      url: Uri.parse('https://mail.example.com/mcp'),
      signIn: McpSignIn.active,
      state: state,
      error: 'The sign-in could not be renewed.',
    );
    final all = app.thisPhone.services.all
      ..value = [mail(McpConnectionState.ready)];
    await app.pump(tester, at: _one('mail'), look: tall);
    expect(find.text(words.connectorSignedIn), findsOneWidget);
    expect(find.text(words.connectorSignInAgain), findsNothing);
    all.value = [mail(McpConnectionState.failed)];
    await tester.pumpAndSettle();
    expect(find.text(words.connectorSignedIn), findsOneWidget);
    await tester.shoot('services/not renewed');
    await _tap(tester, find.text(words.connectorSignInAgain));
    expect(app.thisPhone.calls, contains(startsWith('sign in')));
  });

  testWidgets('a key that belongs in the address is asked for there', (
    tester,
  ) async {
    const start = 'https://server.example.com/@owner/server/mcp';
    final app = _app();
    app.thisPhone.services.all.value = [
      McpServer(
        name: 'web',
        url: Uri.parse('$start?api_key=***&profile=home'),
        state: McpConnectionState.needsLogin,
        error: 'The server wants a login.',
      ),
    ];
    await app.pump(tester, at: _one('web'), look: tall);
    expect(find.text(words.servicesAddressKey), findsOneWidget);
    expect(find.text(words.servicesAddressKeyText), findsOneWidget);
    // The service does not say which key it wants.
    expect(button(words.servicesEnterKey), findsOneWidget);
    await tester.shoot('services/key_in_address');
    await _tap(tester, button(words.servicesAddressChange));
    await _type(tester, '$start?api_key=new-key&profile=home', 0);
    await _tap(tester, button(words.appSave));
    expect(app.thisPhone.calls, ['save web']);
    expect(_server(app, 'web').url!.queryParameters['api_key'], 'new-key');
    expect(find.text(words.servicesAddressKey), findsNothing);
  });

  testWidgets('its name is changed and nothing else', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.text(words.servicesEdit));
    await _type(tester, 'home', 1);
    expect(find.text(words.servicesNameTaken), findsOneWidget);
    await _type(tester, 'Our Wiki', 1);
    await _tap(tester, button(words.appSave));
    expect(app.thisPhone.calls, ['save notion']);
    expect(_server(app, 'notion').title, 'Our Wiki');
    expect(_server(app, 'notion').hasCredential, isTrue);
    expect(find.text('Our Wiki'), findsWidgets);
  });

  testWidgets('another host is said to be another service', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.text(words.servicesEdit));
    await _type(tester, 'https://mcp.notion.com/v2', 0);
    expect(find.text(words.servicesOther), findsNothing);
    // Whoever listens there could be somebody else.
    await _type(tester, 'http://mcp.notion.com/v2', 0);
    expect(
      find.text('${words.servicesOther}\n${words.servicesNotPrivate}'),
      findsOneWidget,
    );
    expect(tester.widget<FcButton>(button(words.appSave)).onPressed, isNotNull);
    await _type(tester, 'https://other.example/mcp', 0);
    expect(find.text(words.servicesOther), findsOneWidget);
    await _tap(tester, button(words.appSave));
    expect(_server(app, 'notion').url!.host, 'other.example');
  });

  testWidgets('a header is added and taken away', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    Future<void> addHeader(String name) async {
      await _tap(tester, find.text(words.servicesHeaderAdd));
      await tester.enterText(find.byType(EditableText).last, name);
      await _tap(tester, find.text(words.appAdd));
    }

    await _tap(tester, find.text(words.servicesEdit));
    await addHeader('Host');
    expect(find.text(words.servicesValueBadName), findsOneWidget);
    await addHeader('X-Team');
    await tester.enterText(field('x-team'), 'blue');
    await _tap(tester, button(words.appSave));
    expect(_server(app, 'notion').headers, {'x-team'});
    await _tap(tester, find.text(words.servicesEdit));
    await _tap(
      tester,
      find.bySemanticsLabel(words.servicesValueRemove('x-team')),
    );
    await _tap(tester, button(words.appSave));
    expect(_server(app, 'notion').headers, isEmpty);
  });

  testWidgets('a changed command is allowed again', (tester) async {
    final app = _app();
    app.thisPhone.services
      ..programState = McpConnectionState.ready
      ..all.value = [
        const McpServer.program(
          name: 'files',
          program: McpProgram(
            command: 'npx',
            arguments: ['files', r'--key=${api_key}'],
            variables: {'api_key'},
            workspaceOf: 'default',
          ),
          hasCredential: true,
          state: McpConnectionState.ready,
        ),
      ];
    await app.pump(tester, at: _one('files'), look: tall);
    await _tap(tester, find.text(words.servicesEdit));
    // Nothing runs that did not run before.
    expect(button(words.appSave), findsOneWidget);
    await _type(tester, r'npx files@2 --key=${api_key} "', 0);
    expect(find.text(words.servicesOneCommand), findsOneWidget);
    await _type(tester, r'npx files@2 --key=${api_key}', 0);
    expect(find.text(words.servicesOther), findsNothing);
    expect(button(words.appSave), findsNothing);
    await _tap(tester, button(words.servicesAllow));
    var program = _server(app, 'files').program!;
    expect(program.arguments, ['files@2', r'--key=${api_key}']);
    expect(program.workspaceOf, 'default');

    await _tap(tester, find.text(words.servicesEdit));
    await _type(tester, 'npx others', 0);
    expect(find.text(words.servicesOther), findsOneWidget);
    await _tap(tester, button(words.servicesAllow));
    program = _server(app, 'files').program!;
    expect(program.workspaceOf, isNull);
  });

  testWidgets('a missing key is entered where it is said', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('home'), look: tall);
    expect(find.text(words.servicesRefused), findsOneWidget);
    await _tap(tester, find.text(words.servicesEnterKey));
    await tester.enterText(find.byType(EditableText), 'abc123');
    await _tap(tester, find.text(words.appSave));
    expect(app.thisPhone.calls, contains('save home'));
    expect(find.text(words.servicesKeyStored), findsOneWidget);
    expect(find.text(words.servicesRefused), findsNothing);
  });

  testWidgets('its tools are listed also when no agent may use it', (
    tester,
  ) async {
    final app = _app();
    final services = app.thisPhone.services;
    services.all.value = [
      McpServer(
        name: 'notion',
        url: Uri.https('mcp.notion.com', '/mcp'),
        state: McpConnectionState.ready,
        toolCount: 1,
        agentIds: const {},
      ),
    ];
    await app.pump(tester, at: _one('notion'), look: tall);
    expect(find.text(words.servicesWhoNone), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Search all pages.'), findsOneWidget);
    // There is no key to take away.
    expect(find.bySemanticsLabel(words.servicesKeyRemove), findsNothing);
  });

  testWidgets('has its name in the bar once the page shows it no more', (
    tester,
  ) async {
    await _app().pump(tester, at: _one('notion'), look: AppLooks.smallest);
    final page = find.descendant(
      of: find.byType(ServicePage),
      matching: find.byType(FcPage),
    );
    expect(tester.widget<FcPage>(page).title, isEmpty);
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.widget<FcPage>(page).title, 'Notion');
  });

  testWidgets('its key is taken away after asking', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.bySemanticsLabel(words.servicesKeyRemove));
    expect(app.thisPhone.calls, isEmpty);
    await _tap(tester, find.text(words.appRemove));
    expect(app.thisPhone.calls, ['remove credential notion']);
    expect(find.text(words.servicesKeyNone), findsOneWidget);
  });

  testWidgets('who may use it is chosen agent by agent', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    expect(find.text('Search'), findsOneWidget);
    await _tap(tester, find.text('Nova'));
    expect(_server(app, 'notion').agentIds, {'default', 'otto'});
    expect(find.text(words.servicesWhoSome), findsOneWidget);
    // Everybody again is said as no list at all.
    await _tap(tester, find.text('Nova'));
    expect(_server(app, 'notion').agentIds, isNull);
  });

  testWidgets('taps while the first one is being saved all count', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    final gate = Completer<void>();
    app.thisPhone.delay = gate.future;
    await tester.tap(find.text('Nova').first);
    await tester.pump();
    await tester.tap(find.text('Otto').first);
    await tester.pump();
    // Shown at once.
    expect(find.text(words.servicesWhoSome), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(_server(app, 'notion').agentIds, {'default'});
  });

  testWidgets('the last tap counts also when the page is left', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    final gate = Completer<void>();
    app.thisPhone.delay = gate.future;
    await tester.tap(find.text('Nova').first);
    await tester.pump();
    await tester.tap(find.text('Otto').first);
    await tester.pump();
    app.navigator.place = const Place().covered(
      const SettingsCover([ServicesSpot()]),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text(words.servicesWhoSome), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(_server(app, 'notion').agentIds, {'default'});
  });

  testWidgets('a choice that could not be saved is taken back', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
    await _tap(tester, find.text('Nova'));
    expect(find.text(words.troubleBroken), findsOneWidget);
    expect(find.text(words.servicesWhoAll), findsOneWidget);
  });

  testWidgets('a key repeated in an error is never shown', (tester) async {
    final key = 'k' * 24;
    final app = _app();
    await app.pump(tester, at: _one('home'), look: tall);
    await _tap(tester, find.text(words.servicesEnterKey));
    await tester.enterText(find.byType(EditableText), key);
    app.thisPhone.nextTrouble = Trouble(
      TroubleKind.rejected,
      detail: 'Bad token $key',
    );
    await _tap(tester, find.text(words.appSave));
    expect(find.textContaining('Bad token …'), findsOneWidget);
    expect(find.textContaining(key), findsNothing);
  });

  testWidgets('it is turned off and on again', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.text(words.servicesUse));
    expect(_server(app, 'notion').isEnabled, isFalse);
    expect(find.text('Search'), findsNothing);
    expect(find.textContaining(words.servicesOff), findsOneWidget);
  });

  testWidgets('removing asks, says what is lost and leaves', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await _tap(tester, find.text(words.servicesRemove));
    expect(find.text(words.servicesRemoveKeyText), findsOneWidget);
    await _tap(tester, find.text(words.appRemove));
    expect(app.thisPhone.calls, contains('remove notion'));
    expect(app.navigator.place.covers.single.trail, [const ServicesSpot()]);
  });

  testWidgets('one that is removed while open says so', (tester) async {
    final app = _app();
    await app.pump(tester, at: _one('notion'), look: tall);
    await app.thisPhone.services.remove('notion');
    await tester.pumpAndSettle();
    expect(find.text(words.servicesGone), findsOneWidget);
  });

  testWidgets('long names and what a service says fit a small phone', (
    tester,
  ) async {
    final name = 'a-very-long-name-${'x' * 40}';
    for (final at in [_list, _one(name)]) {
      final app = _app();
      app.thisPhone.services.all.value = [
        McpServer(
          name: name,
          url: Uri.https('${'sub.' * 20}example.com', '/mcp'),
          state: McpConnectionState.failed,
          error: 'خطأ \u202e ${'long ' * 80}',
        ),
      ];
      await app.pump(tester, at: at, look: AppLooks.smallest);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('\u202e'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('targets and labels, and nothing moves at rest', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (look, guideline) in [
      (AppLooks.material, androidTapTargetGuideline),
      (AppLooks.glass, iOSTapTargetGuideline),
    ]) {
      for (final at in [_list, _one('home'), _one('notion')]) {
        await _app().pump(tester, at: at, look: look);
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox());
      }
    }
    handle.dispose();
  });
}
