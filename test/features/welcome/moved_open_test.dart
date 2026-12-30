import 'package:fc_design/fc_design.dart' show FcRow;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

const _welcome = Place(covers: [WelcomeCover()]);

/// A phone that has just moved in, and says [notices].
TestApp _app(List<MigrationNotice> notices) => TestApp(
  preferences: const {},
  thisPhone: FakeThisPhone(
    state: PhoneReady(
      movedIn: MigrationReport(
        finishedAt: DateTime(2026, 3, 18),
        counts: const MigrationCounts(agents: 1),
        notices: notices,
      ),
    ),
  ),
);

/// What is worth knowing, in the order of the page.
List<String> _shown(WidgetTester tester) => [
  for (final row in tester.widgetList<FcRow>(find.byType(FcRow))) row.title,
];

typedef _Change = void Function(TestApp app);

/// Something the user or a later start puts right with one of [ends]. Until then
/// [title] is shown.
typedef _Case = ({
  String title,
  MigrationNoticeKind kind,
  Map<String, Object> values,
  _Change begin,
  Map<String, _Change> ends,
});

/// The account `mine` at [address].
void _account(
  TestApp app, {
  String id = 'mine',
  String name = 'Mine',
  String address = 'https://llm.example.com/v1',
  bool isOn = true,
}) => app.thisPhone.accounts.all.value = [
  ...app.thisPhone.accounts.all.value.where((it) => it.id != id),
  accountNamed(
    id,
    name,
    isConnected: isOn,
    isCustom: true,
    auth: const {ProviderAuth.none, ProviderAuth.apiKey},
    baseUrl: Uri.parse(address),
  ),
];

void _noAccount(TestApp app) => app.thisPhone.accounts.all.value = const [];

/// The service `notes`.
void _service(
  TestApp app, {
  String address = 'https://notes.example.com/mcp',
  bool isOn = true,
  bool hasCredential = false,
  McpConnectionState state = McpConnectionState.off,
}) => app.thisPhone.services.all.value = [
  McpServer(
    name: 'notes',
    url: Uri.parse(address),
    isEnabled: isOn,
    hasCredential: hasCredential,
    state: state,
  ),
];

void _program(TestApp app, McpConnectionState state) =>
    app.thisPhone.services.all.value = [
      McpServer.program(
        name: 'files',
        program: const McpProgram(command: 'npx'),
        state: state,
      ),
    ];

void _noService(TestApp app) => app.thisPhone.services.all.value = const [];

void _messenger(
  TestApp app, {
  String id = 'telegram',
  bool isSetUp = true,
  Map<String, Object?> settings = const {},
}) {
  app.thisPhone.channels.put(
    ChannelView(
      id: id,
      name: id == 'telegram' ? 'Telegram' : 'WhatsApp',
      isConfigured: isSetUp,
      isEnabled: isSetUp,
      state: isSetUp ? 'connected' : 'off',
    ),
  );
  app.thisPhone.settings['channels.$id'] = settings;
}

void _noMessenger(TestApp app) => _messenger(app, isSetUp: false);

void _routine(
  TestApp app, {
  bool isOn = true,
  bool isDone = false,
  String schedule = '30 7 * * 1-5',
}) => app.machine.routines!.all.value = [
  Routine(
    id: 'briefing',
    machineId: 'phone',
    agentId: 'default',
    name: 'Briefing',
    timing: RunByCron(schedule),
    isEnabled: isOn,
    isDone: isDone,
  ),
];

void _noRoutine(TestApp app) => app.machine.routines!.all.value = const [];

void _mail(TestApp app, {bool hasPassword = false}) =>
    app.thisPhone.mail.all.value = [
      MailAccount(
        id: 'ana',
        address: 'ana@example.com',
        imap: const MailServer('imap.example.com', 993, startsPlain: false),
        smtp: const MailServer('smtp.example.com', 465, startsPlain: false),
        hasPassword: hasPassword,
      ),
    ];

void _agent(TestApp app, {ModelRef? model}) =>
    app.thisPhone.agents.all.value = [
      agentNamed('Molty'),
      agentNamed('Nova', id: 'nova', isDefault: false, model: model),
    ];

void _noAgent(TestApp app) =>
    app.thisPhone.agents.all.value = [agentNamed('Molty')];

void _oldKey(TestApp app) => app.thisPhone.connections.clients.value = [
  ClientRecord(
    id: 'old',
    kind: ClientKind.accessKey,
    label: 'Version 1',
    createdAt: DateTime(2026, 3, 18),
    canApprove: true,
    canAdminister: false,
  ),
];

void _reach(TestApp app, GatewayReach reach) =>
    app.thisPhone.connections.status.value = GatewayStatus(reach: reach);

final List<_Case> _cases = [
  for (final reason in ['password', 'query'])
    (
      title: 'Mine is off',
      kind: MigrationNoticeKind.providerOff,
      values: {'name': 'mine', 'reason': reason},
      begin: (app) => _account(app, isOn: false),
      ends: {'connected': _account, 'removed': _noAccount},
    ),
  (
    title: 'Mine is off',
    kind: MigrationNoticeKind.providerOff,
    values: {'name': 'custom', 'reason': 'noAddress'},
    begin: (app) => app.thisPhone.settings['providers.custom.name'] = 'Mine',
    // It is in no list, so this is another one.
    ends: {'entered again': (app) => _account(app, id: 'mine-2')},
  ),
  (
    title: 'Mine',
    kind: MigrationNoticeKind.addressNotEncrypted,
    values: {'kind': 'provider', 'name': 'mine'},
    begin: (app) => _account(app, address: 'http://8.8.8.8:8000/v1'),
    ends: {
      'encrypted': _account,
      'at home': (app) => _account(app, address: 'http://192.168.1.5:8000/v1'),
      'disconnected': (app) =>
          _account(app, address: 'http://8.8.8.8:8000/v1', isOn: false),
      'removed': _noAccount,
    },
  ),
  (
    title: 'notes',
    kind: MigrationNoticeKind.addressNotEncrypted,
    values: {'kind': 'mcp', 'name': 'notes'},
    begin: (app) => _service(app, address: 'http://notes.example.com/mcp'),
    ends: {
      'encrypted': _service,
      'turned off': (app) =>
          _service(app, address: 'http://notes.example.com/mcp', isOn: false),
      'removed': _noService,
    },
  ),
  (
    title: 'notes is off',
    kind: MigrationNoticeKind.mcpServerOff,
    values: {'server': 'notes', 'reason': 'headers'},
    begin: (app) => _service(app, isOn: false),
    ends: {'turned on': _service, 'removed': _noService},
  ),
  (
    title: 'Notes is off',
    kind: MigrationNoticeKind.mcpServerOff,
    values: {'server': 'Notes', 'reason': 'noAddress'},
    begin: _noService,
    ends: {'entered again': _service},
  ),
  (
    title: 'The service files waits for you',
    kind: MigrationNoticeKind.mcpServerAsks,
    values: {'server': 'files'},
    begin: (app) => _program(app, McpConnectionState.needsConsent),
    ends: {
      'allowed': (app) => _program(app, McpConnectionState.needsLinux),
      'removed': _noService,
    },
  ),
  (
    title: 'WhatsApp has to be linked again',
    kind: MigrationNoticeKind.channelUnsupported,
    values: {'channel': 'whatsapp'},
    begin: (app) => _messenger(app, id: 'whatsapp', isSetUp: false),
    ends: {'linked': (app) => _messenger(app, id: 'whatsapp')},
  ),
  for (final (kind, policy, title) in [
    (
      MigrationNoticeKind.channelNowAsks,
      'ask',
      'New people on Telegram need your permission',
    ),
    (
      MigrationNoticeKind.channelStaysOpen,
      'open',
      'Everybody can still write to your agent on Telegram',
    ),
    (
      MigrationNoticeKind.channelNowListed,
      'allowlist',
      'On Telegram, only people you add get an answer',
    ),
  ])
    (
      title: title,
      kind: kind,
      values: {'channel': 'telegram'},
      begin: (app) => _messenger(app, settings: {'dm_policy': policy}),
      ends: {
        'changed': (app) => _messenger(app, settings: {'dm_policy': 'off'}),
        'removed': _noMessenger,
      },
    ),
  (
    title: 'Groups on Telegram go on',
    kind: MigrationNoticeKind.channelGroupsGoOn,
    values: {'channel': 'telegram'},
    begin: (app) => _messenger(
      app,
      settings: {
        'groups': {
          '-7': {'enabled': false},
          '-8': {'enabled': true},
        },
      },
    ),
    ends: {
      'turned off': (app) => _messenger(
        app,
        settings: {
          'groups': {
            '-7': {'enabled': false},
          },
        },
      ),
      'removed': _noMessenger,
    },
  ),
  (
    title: 'notes needs its key again',
    kind: MigrationNoticeKind.secretMissing,
    values: {'kind': 'mcp', 'name': 'notes'},
    begin: (app) => _service(app, state: McpConnectionState.needsLogin),
    ends: {
      'entered': (app) => _service(app, hasCredential: true),
      // It has never needed it.
      'answering': (app) => _service(app, state: McpConnectionState.ready),
      'removed': _noService,
    },
  ),
  (
    title: 'Brave needs its key again',
    kind: MigrationNoticeKind.secretMissing,
    values: {'kind': 'search', 'name': 'brave'},
    begin: (app) => app.thisPhone.webSearch.state.value = const WebSearchState(
      withKey: {SearchService.tavily},
    ),
    ends: {
      'entered': (app) => app.thisPhone.webSearch.state.value =
          const WebSearchState(withKey: {SearchService.brave}),
    },
  ),
  (
    title: 'ana@example.com needs its password',
    kind: MigrationNoticeKind.secretMissing,
    values: {'kind': 'email', 'name': 'ana@example.com'},
    begin: _mail,
    ends: {
      'entered': (app) => _mail(app, hasPassword: true),
      'removed': (app) => app.thisPhone.mail.all.value = const [],
    },
  ),
  (
    title: 'Enter your email account again',
    kind: MigrationNoticeKind.mailAccountUnusable,
    values: {'account': 'ana@example.com'},
    begin: (_) {},
    ends: {'entered': (app) => _mail(app, hasPassword: true)},
  ),
  (
    title: '1 routine is paused',
    kind: MigrationNoticeKind.routinePaused,
    values: {'job': 'briefing', 'agent': 'default', 'reason': 'schedule'},
    begin: (app) => _routine(app, isOn: false),
    ends: {
      'turned on': _routine,
      'over': (app) => _routine(app, isOn: false, isDone: true),
      'deleted': _noRoutine,
    },
  ),
  (
    title: 'The heartbeat is a routine now',
    kind: MigrationNoticeKind.heartbeatIsRoutine,
    values: {'job': 'briefing', 'agent': 'default', 'isOn': false},
    begin: (app) => _routine(app, isOn: false),
    ends: {'turned on': _routine, 'deleted': _noRoutine},
  ),
  (
    title: 'Briefing needs to know where you are',
    kind: MigrationNoticeKind.placeNeedsPermission,
    values: {'job': 'briefing'},
    begin: (app) {
      _routine(app);
      app.thisPhone.triggers.places.access.value = PlaceAccess.denied;
    },
    ends: {
      'allowed': (app) =>
          app.thisPhone.triggers.places.access.value = PlaceAccess.granted,
      'turned off': (app) => _routine(app, isOn: false),
      'deleted': _noRoutine,
    },
  ),
  (
    title: 'Briefing runs only on its days now',
    kind: MigrationNoticeKind.routineOnItsDays,
    values: {'job': 'briefing', 'agent': 'default'},
    begin: _routine,
    ends: {
      'every day': (app) => _routine(app, schedule: '30 7 * * *'),
      'deleted': _noRoutine,
    },
  ),
  (
    title: 'Your routines may do what they did before',
    kind: MigrationNoticeKind.routinesMayGoOn,
    values: {},
    begin: _routine,
    ends: {'deleted': _noRoutine},
  ),
  (
    title: 'Nova uses the default model now',
    kind: MigrationNoticeKind.modelUnknown,
    values: {'agent': 'nova'},
    begin: _agent,
    ends: {
      'chosen': (app) => _agent(app, model: const ModelRef('openai', 'big')),
      'deleted': _noAgent,
    },
  ),
  (
    title: 'The default model has changed',
    kind: MigrationNoticeKind.modelUnknown,
    values: {},
    begin: (_) {},
    ends: {
      'chosen': (app) =>
          app.thisPhone.settings['model.default'] = 'anthropic/big',
    },
  ),
  (
    title: 'Nova knew more than fits into its memory',
    kind: MigrationNoticeKind.memoryOverLimit,
    values: {'agent': 'nova', 'document': 'memory', 'count': 2, 'file': 'x.md'},
    begin: _agent,
    ends: {'deleted': _noAgent},
  ),
  (
    title: 'Your network can still reach this phone',
    kind: MigrationNoticeKind.gatewayStaysOpen,
    values: {},
    begin: (app) => _reach(app, GatewayReach.network),
    ends: {'closed': (app) => _reach(app, GatewayReach.loopback)},
  ),
  (
    title: 'The key for this phone is short',
    kind: MigrationNoticeKind.gatewayKeyIsShort,
    values: {},
    begin: _oldKey,
    ends: {
      'removed': (app) => app.thisPhone.connections.clients.value = const [],
    },
  ),
];

void main() {
  group('a note goes when it is put right', () {
    for (final (:title, :kind, :values, :begin, :ends) in _cases) {
      for (final MapEntry(key: how, value: end) in ends.entries) {
        testWidgets('$title: $how (${values['reason'] ?? kind.name})', (
          tester,
        ) async {
          final app = _app([MigrationNotice(kind, values)]);
          begin(app);
          await app.pump(tester, at: _welcome);
          expect(_shown(tester), [title]);
          expect(find.text(shownWords.welcomeMoved), findsNothing);
          end(app);
          await tester.pumpAndSettle();
          expect(_shown(tester), isEmpty);
          expect(find.text(shownWords.welcomeMoved), findsOneWidget);
        });
      }
    }
  });

  testWidgets('one that asks for something leads to where it is done', (
    tester,
  ) async {
    final app = _app([
      MigrationNotice(MigrationNoticeKind.providerOff, const {
        'name': 'mine',
        'reason': 'password',
      }),
    ]);
    _account(app, name: 'Studio', isOn: false);
    await app.pump(tester, at: _welcome);
    await tester.tap(find.text('Studio is off'));
    await tester.pumpAndSettle();
    expect(
      app.navigator.place.covers.last,
      const SettingsCover([AccountSpot('mine')]),
    );
    expect(find.text(shownWords.accountsGone), findsNothing);
    await tester.tap(find.text(shownWords.accountsConnect));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers.last, const AddAccountCover('mine'));
    expect(find.text('https://llm.example.com/v1'), findsWidgets);
  });

  testWidgets('what became of the old data is said for good', (tester) async {
    final app = _app([
      for (final (kind, values)
          in const <(MigrationNoticeKind, Map<String, Object>)>[
            (MigrationNoticeKind.settingsDamaged, {'recovered': true}),
            (MigrationNoticeKind.fileUnreadable, {'file': 'a'}),
            (MigrationNoticeKind.chatDamaged, {'saved': 1, 'lost': 1}),
            (MigrationNoticeKind.chatsMissing, {'count': 1}),
            (MigrationNoticeKind.attachmentsDamaged, {'count': 1}),
            (MigrationNoticeKind.skillUnreadable, {'skill': 'a'}),
            // Also if a routine has this name: it need not do the same.
            (MigrationNoticeKind.automationLeftOut, {'name': 'briefing'}),
            (MigrationNoticeKind.searchServiceUnsupported, {'service': 'a'}),
            (MigrationNoticeKind.pluginsLeftOut, {}),
          ])
        MigrationNotice(kind, values),
    ]);
    _routine(app);
    await app.pump(tester, at: _welcome, look: AppLooks.iPad);
    expect(_shown(tester), hasLength(9));
  });

  testWidgets('routines are counted that are still paused', (tester) async {
    final app = _app([
      for (final id in ['a', 'b', 'c'])
        MigrationNotice(MigrationNoticeKind.routinePaused, {
          'job': id,
          'reason': 'schedule',
        }),
    ]);
    app.machine.routines!.all.value = [
      for (final id in ['a', 'b'])
        Routine(
          id: id,
          machineId: 'phone',
          agentId: 'default',
          name: id,
          timing: const RunByCron('0 9 * * *'),
          isEnabled: false,
        ),
    ];
    await app.pump(tester, at: _welcome);
    expect(_shown(tester), ['2 routines are paused']);
  });
}
