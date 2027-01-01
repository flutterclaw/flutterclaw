import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart'
    show PermissionState, PhoneAbility, SwitchState;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/may/guessed_needs.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

ToolView _tool(String name, String set, ToolRisk risk, {bool works = true}) =>
    ToolView(
      descriptor: ToolDescriptor(
        name: name,
        description: name,
        parameters: const {'type': 'object'},
        toolset: set,
        risk: risk,
      ),
      isEnabled: true,
      isAvailable: works,
    );

AgentTools _tools({bool hasMail = true}) => AgentTools(
  sets: const [],
  tools: [
    _tool('calendar', 'personal', ToolRisk.control),
    _tool('reminders', 'personal', ToolRisk.control),
    _tool('location', 'personal', ToolRisk.readPrivate),
    _tool('notifications', 'personal', ToolRisk.readPrivate),
    _tool('email', 'email', ToolRisk.outbound, works: hasMail),
    _tool('send_message', 'messaging', ToolRisk.outbound),
    // As `McpTool` of the runtime rates them: what says that it only reads needs
    // no permission, and what says nothing may change something.
    _tool('mcp_notion_search', 'mcp-notion', ToolRisk.read),
    _tool('mcp_notion_write', 'mcp-notion', ToolRisk.outbound),
    _tool('mcp_notion_wipe', 'mcp-notion', ToolRisk.control),
    _tool('mcp_todoist_find', 'mcp-todoist', ToolRisk.outbound),
    _tool('mcp_todoist_add', 'mcp-todoist', ToolRisk.outbound),
    _tool('mcp_todoist_drop', 'mcp-todoist', ToolRisk.control),
  ],
);

const _title = 'What may it do by itself?';
const _task = 'Tell me my appointments every morning';

void main() {
  Finder mayRow(String title) => find.widgetWithText(FcSwitchRow, title).last;

  Future<TestApp> showNew(
    WidgetTester tester, {
    bool hasMail = true,
    void Function(TestApp app)? prepare,
    Place? at,
  }) => showRoutines(
    tester,
    at: at ?? editorPlace(),
    samples: false,
    prepare: (app) {
      app.thisPhone.agents.toolsOfAll = _tools(hasMail: hasMail);
      prepare?.call(app);
    },
  );

  Future<void> write(WidgetTester tester, String task) async {
    await typeInto(tester, 'What should it do?', task);
    await tapOn(tester, buttonNamed('Add'));
  }

  Set<String> allowed(TestApp app) => {
    for (final rule in app.thisPhone.agents.rules.value) rule.toolName,
  };

  test('words count as a whole, in any case and in any language', () {
    expect(speaksOf('My CALENDAR, please', 'agenda, calendar'), isTrue);
    expect(speaksOf('Calendars', 'calendar'), isFalse);
    expect(speaksOf('Calendars', 'calendar*'), isTrue);
    expect(speaksOf('Mira mis correos', 'correo, correos'), isTrue);
    expect(speaksOf('¿Qué reunión tengo?', 'reunión'), isTrue);
    expect(speaksOf('reuniónes', 'reunión'), isFalse);
    expect(speaksOf('send a\n message', 'send a message'), isTrue);
    expect(speaksOf('毎朝カレンダーを見て', '*カレンダー*'), isTrue);
    expect(speaksOf('毎朝カレンダーを見て', 'カレンダー'), isFalse);
    expect(speaksOf('اعرض رسائل البريد', 'رسائل، تقويم'), isTrue);
    expect(speaksOf('anything', ' , *'), isFalse);
  });

  group('a new routine', () {
    testWidgets('asks once for what its task needs, before it is saved', (
      tester,
    ) async {
      final app = await showNew(tester);
      await write(tester, _task);
      expect(find.text(_title), findsOneWidget);
      // Nothing happens without the yes of the user.
      expect(bookOf(app).all.value, isEmpty);
      expect(allowed(app), isEmpty);
      expect(app.phone.requested, isEmpty);
      expect(mayRow('Calendar'), findsOneWidget);
      expect(find.widgetWithText(FcSwitchRow, 'Email'), findsNothing);
      await tester.shoot('routines/needs');

      await tapOn(tester, buttonNamed('Allow and add'));
      expect(find.text(_title), findsNothing);
      expect(bookOf(app).all.value.single.prompt, _task);
      expect(allowed(app), {'calendar'});
    });

    testWidgets('can be added without it', (tester) async {
      final app = await showNew(
        tester,
        prepare: (app) => app.phone.setPermission(
          PhoneAbility.calendar,
          PermissionState.notAsked,
        ),
      );
      await write(tester, _task);
      await tapOn(tester, buttonNamed('Add without'));
      expect(bookOf(app).all.value, hasLength(1));
      expect(allowed(app), isEmpty);
      expect(app.phone.requested, isEmpty);
    });

    testWidgets('is not saved when the question is closed', (tester) async {
      final app = await showNew(tester);
      await write(tester, _task);
      await app.navigator.popRoute();
      await tester.pumpAndSettle();
      expect(find.text(_title), findsNothing);
      expect(bookOf(app).all.value, isEmpty);
      expect(app.navigator.place.covers, hasLength(1));
      // Nothing was decided.
      await tapOn(tester, buttonNamed('Add'));
      expect(find.text(_title), findsOneWidget);
    });

    testWidgets('allows only what stays on', (tester) async {
      final app = await showNew(tester);
      await write(tester, 'Tell me my appointments and the weather');
      await tapOn(tester, mayRow('Location'));
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(allowed(app), {'calendar'});
    });

    testWidgets('asks nothing when the task needs nothing', (tester) async {
      final app = await showNew(tester);
      await write(tester, 'Remind me to drink water');
      expect(find.text(_title), findsNothing);
      expect(bookOf(app).all.value, hasLength(1));
    });

    testWidgets('asks nothing that is allowed already', (tester) async {
      final app = await showNew(tester);
      await typeInto(tester, 'What should it do?', _task);
      expect(
        find.textContaining('Your task probably needs it'),
        findsOneWidget,
      );
      await tapOn(tester, mayRow('Calendar'));
      await tapOn(tester, buttonNamed('Add'));
      expect(find.text(_title), findsNothing);
      expect(allowed(app), {'calendar'});
    });

    testWidgets('asks for what its example needs', (tester) async {
      final app = await showNew(tester, at: listPlace);
      await tapOn(tester, find.text('Morning briefing'));
      await tapOn(tester, buttonNamed('Add'));
      expect(find.text(_title), findsOneWidget);
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(allowed(app), {'calendar', 'reminders', 'location'});
    });

    testWidgets('asks nothing for an example that was written over', (
      tester,
    ) async {
      final app = await showNew(tester, at: listPlace);
      await tapOn(tester, find.text('Morning briefing'));
      await write(tester, 'Remind me to drink water');
      expect(find.text(_title), findsNothing);
      expect(allowed(app), isEmpty);
    });

    testWidgets('can use a service it speaks of, except what deletes there', (
      tester,
    ) async {
      final app = await showNew(tester);
      await write(tester, 'Add my ideas of the day to Todoist');
      expect(
        find.descendant(
          of: mayRow('Todoist'),
          matching: find.textContaining('without asking you'),
        ),
        findsOneWidget,
      );
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(allowed(app), {'mcp_todoist_find', 'mcp_todoist_add'});
    });

    testWidgets('changes something in a service that it can read anyway only '
        'when the user turns it on', (tester) async {
      final app = await showNew(tester);
      await write(tester, 'Sum up what is new in Notion');
      expect(tester.widget<FcSwitchRow>(mayRow('Notion')).value, isFalse);
      await tapOn(tester, mayRow('Notion'));
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(allowed(app), {'mcp_notion_write'});
    });

    testWidgets('waits for a switch in the settings of the phone', (
      tester,
    ) async {
      const ability = PhoneAbility.notifications;
      final app = await showNew(
        tester,
        prepare: (app) => app.phone
          ..switches[ability] = SwitchState.off
          ..setPermission(ability, PermissionState.notAsked)
          ..userAnswers[ability] = PermissionState.notAsked,
      );
      await write(tester, 'Sum up my notifications and my appointments');
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(bookOf(app).all.value, isEmpty);
      final row = mayRow('Notifications of other apps');
      expect(tester.widget<FcSwitchRow>(row).value, isTrue);

      // The user has turned it on there and comes back.
      app.phone.switches.remove(ability);
      app.phone.setPermission(ability, PermissionState.granted);
      await tester.pumpAndSettle();
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(allowed(app), {'calendar', 'notifications'});
    });

    testWidgets('has no name of an idea that was given up', (tester) async {
      final app = await showNew(tester, at: listPlace);
      await tapOn(tester, find.text('Morning briefing'));
      await typeInto(tester, 'What should it do?', '');
      await write(tester, 'Water the plants');
      expect(bookOf(app).all.value.single.name, 'Water the plants');
    });

    testWidgets('asks the system at once, and says when it refuses', (
      tester,
    ) async {
      final app = await showNew(
        tester,
        prepare: (app) => app.phone
          ..setPermission(PhoneAbility.calendar, PermissionState.notAsked)
          ..userAnswers[PhoneAbility.calendar] = PermissionState.denied,
      );
      await write(tester, _task);
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(app.phone.requested, [PhoneAbility.calendar]);
      expect(find.text(_title), findsOneWidget);
      expect(bookOf(app).all.value, isEmpty);
      expect(allowed(app), isEmpty);
      expect(
        find.descendant(
          of: mayRow('Calendar'),
          matching: find.textContaining('settings of the phone'),
        ),
        findsOneWidget,
      );
      await tester.shoot('routines/needs-refused');
      await tapOn(tester, buttonNamed('Open settings'));
      expect(app.outside.calls, contains('system settings'));

      // The user comes back from there.
      app.phone.setPermission(PhoneAbility.calendar, PermissionState.granted);
      await tester.pumpAndSettle();
      await tapOn(tester, buttonNamed('Allow and add'));
      expect(allowed(app), {'calendar'});
    });

    testWidgets('leads to where an account of email is connected', (
      tester,
    ) async {
      final app = await showNew(tester, hasMail: false);
      await write(tester, 'Sum up my inbox');
      expect(find.text(_title), findsOneWidget);
      await tapOn(tester, rowNamed('Email'));
      expect(find.text(_title), findsNothing);
      expect(
        app.navigator.place.covers.last,
        isA<SettingsCover>().having(
          (cover) => cover.trail.last,
          'trail',
          isA<EmailSpot>(),
        ),
      );
      expect(bookOf(app).all.value, isEmpty);
    });
  });

  group('a routine that is changed', () {
    Future<TestApp> showOld(WidgetTester tester) => showNew(
      tester,
      at: editorPlace('phone', 'old'),
      prepare: (app) => bookOf(app).all.value = const [
        Routine(
          machineId: 'phone',
          agentId: 'default',
          id: 'old',
          name: 'Mornings',
          prompt: _task,
          timing: RunByCron('30 7 * * *'),
        ),
      ],
    );

    testWidgets('is not asked again about what it said before', (tester) async {
      final app = await showOld(tester);
      await typeInto(tester, 'What should it do?', '$_task. Be short');
      await tapOn(tester, buttonNamed('Save'));
      expect(find.text(_title), findsNothing);
      expect(routineOf(app, 'old').prompt, '$_task. Be short');
    });

    testWidgets('is asked about what is new in it', (tester) async {
      final app = await showOld(tester);
      await typeInto(tester, 'What should it do?', '$_task and my inbox');
      await tapOn(tester, buttonNamed('Save'));
      expect(find.widgetWithText(FcSwitchRow, 'Email'), findsWidgets);
      await tapOn(tester, buttonNamed('Allow and save'));
      expect(allowed(app), {'email'});
    });
  });

  testWidgets('a permission the system refuses leads to its settings', (
    tester,
  ) async {
    final app = await showNew(
      tester,
      prepare: (app) => app.phone.setPermission(
        PhoneAbility.calendar,
        PermissionState.denied,
      ),
    );
    await typeInto(tester, 'What should it do?', _task);
    await tapOn(tester, mayRow('Calendar'));
    expect(tester.widget<FcSwitchRow>(mayRow('Calendar')).value, isFalse);
    await tapOn(tester, buttonNamed('Open settings'));
    expect(app.outside.calls, contains('system settings'));
  });
}
