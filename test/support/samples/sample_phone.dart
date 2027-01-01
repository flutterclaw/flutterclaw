import 'dart:io';

import 'package:flutterclaw/local/this_phone.dart';

import '../fake_this_phone.dart';
import '../shown_language.dart';

/// The agents of this phone in the samples, and all that belongs to them.
final class SamplePhone {
  SamplePhone(this.now);

  final DateTime now;

  static List<AgentProfile> get agents => [
    agentNamed('Molty', description: 'Helps with everything'),
    agentNamed(
      'Nova',
      id: 'nova',
      emoji: '🔭',
      hue: 5,
      description: 'Looks things up and compares them',
      isDefault: false,
    ),
    agentNamed(
      'Otto',
      id: 'otto',
      emoji: '🍋',
      hue: 2,
      description: 'Plans meals and writes shopping lists',
      isDefault: false,
      model: const ModelRef('anthropic', 'claude-haiku-5-5'),
    ),
  ];

  void fill(FakeThisPhone phone) {
    phone.agents.all.value = agents;
    _fillAgent(phone.agents);
    _fillTools(phone.agents);
    _fillServices(phone);
    _fillConnections(phone.connections);
    phone.storage.thrownAway = [
      TrashItem(
        id: 'trash-1',
        kind: TrashKind.agent,
        name: 'Scribe',
        deletedAt: now.subtract(const Duration(days: 4)),
        goneAt: now.add(const Duration(days: 26)),
      ),
      TrashItem(
        id: 'trash-2',
        kind: TrashKind.file,
        name: 'notes/old-list.md',
        deletedAt: now.subtract(const Duration(days: 11)),
        goneAt: now.add(const Duration(days: 19)),
      ),
    ];
  }

  void _fillAgent(FakePhoneAgents agents) {
    const id = 'default';
    agents.documents[(id, AgentDocument.soul)] =
        '# Who you are\n\nYou are Molty, a cheerful lobster who likes short '
        'answers.\n\n- Say what you did, not what you will do.\n'
        '- Ask when something cannot be undone.\n';
    agents.documents[(id, AgentDocument.instructions)] =
        'Lists go to `notes/`. Dates are written like 2026-03-18.\n';
    agents.remembered[(id, AgentDocument.user)] = [
      'Lives in Hamburg and takes the bicycle to work.',
      'Allergic to hazelnuts.',
      'Prefers trains to planes.',
    ];
    agents.remembered[(id, AgentDocument.memory)] = [
      'The shared calendar is called "Family".',
      'Trip plans are in trips/.',
    ];
    agents.skillsOf[id] = [
      SkillInfo(
        name: 'meeting-notes',
        description: 'Turns a recording or loose notes into minutes',
        origin: 'bundled',
        category: 'Writing',
        useCount: 12,
        lastUsedAt: now.subtract(const Duration(days: 2)),
      ),
      SkillInfo(
        name: 'train-tickets',
        description: 'Finds connections and compares prices',
        origin: 'agent',
        category: 'Travel',
        useCount: 3,
        lastUsedAt: now.subtract(const Duration(days: 9)),
      ),
      const SkillInfo(
        name: 'spreadsheet-doctor',
        description: 'Repairs and explains spreadsheets',
        origin: 'hub',
        category: 'Office',
        version: '1.4.0',
        isEnabled: false,
        warnings: ['It sends parts of files to sheets.example.com.'],
        sourceUrl: 'https://skills.example.com/spreadsheet-doctor',
      ),
      SkillInfo(
        name: 'video-cutter',
        description: 'Cuts and joins videos',
        origin: 'hub',
        category: 'Media',
        version: '0.9.2',
        unavailableReason: shownPhrases('Needs the Linux sandbox.'),
        need: const SkillNeed(SkillNeedKind.linux),
      ),
    ];
    agents.listings = const [
      SkillListing(
        reference: 'hub/recipe-box',
        name: 'recipe-box',
        description: 'Collects recipes and scales them',
        author: 'kitchenlab',
        version: '2.1.0',
        isVerified: true,
        installCount: 18400,
      ),
      SkillListing(
        reference: 'hub/plant-care',
        name: 'plant-care',
        description: 'Knows when to water what',
        author: 'greenhand',
        version: '1.0.3',
        installCount: 930,
      ),
    ];
    agents
      ..addFile(id, 'trips/lisbon.md', '# Lisbon\n\nThursday: Alfama\n')
      ..addFile(id, 'notes/shopping.md', '- Coffee\n- Olive oil\n')
      ..addFile(id, 'README.md', 'Files of Molty.\n');
    agents.rules.value = [
      ApprovalRule(
        id: 'rule-1',
        agentId: id,
        toolName: 'calendar',
        scope: 'calendar: list',
        label: shownText(
          'looking at your calendar',
          (say) => say('looking at your calendar'),
        ),
        createdAt: now.subtract(const Duration(days: 20)),
        lastUsedAt: now.subtract(const Duration(minutes: 7)),
      ),
      ApprovalRule(
        id: 'rule-2',
        agentId: id,
        toolName: 'terminal',
        scope: 'sandbox',
        label: shownText(
          'running commands in the sandbox',
          (say) => say('running commands in the sandbox'),
        ),
        createdAt: now.subtract(const Duration(days: 3)),
      ),
    ];
  }

  void _fillTools(FakePhoneAgents agents) {
    ToolView tool(
      String name,
      String set,
      ToolRisk risk, {
      String? unavailable,
    }) => ToolView(
      descriptor: ToolDescriptor(
        name: name,
        description: name,
        parameters: const {'type': 'object'},
        toolset: set,
        risk: risk,
      ),
      isEnabled: true,
      isAvailable: unavailable == null,
      unavailableReason: unavailable,
    );

    agents.toolsOfAll = AgentTools(
      sets: const [
        Toolset('files', 'Read, write and search the files of the workspace'),
        Toolset('web', 'Search the web, read pages and send HTTP requests'),
        Toolset('memory', 'Remember facts and search past conversations'),
        Toolset('terminal', 'Run commands in the Linux sandbox'),
        Toolset('automation', 'Reminders and routines'),
        Toolset('messaging', 'Send messages through the connected channels'),
        Toolset('email', 'Read, sort and send your email'),
        Toolset('personal', 'Calendar, reminders and contacts'),
        Toolset('camera', 'Take pictures'),
        Toolset('mcp-notion', 'Tools of notion'),
      ],
      tools: [
        tool('read_file', 'files', ToolRisk.read),
        tool('write_file', 'files', ToolRisk.write),
        tool('web_search', 'web', ToolRisk.read),
        tool('web_extract', 'web', ToolRisk.read),
        tool('memory', 'memory', ToolRisk.write),
        tool(
          'terminal',
          'terminal',
          ToolRisk.sandbox,
          unavailable: shownText(
            'Linux is not installed',
            (say) => say('Needs the Linux sandbox.'),
          ),
        ),
        tool('cronjob_manage', 'automation', ToolRisk.write),
        tool('send_message', 'messaging', ToolRisk.outbound),
        tool('email', 'email', ToolRisk.outbound),
        tool('calendar', 'personal', ToolRisk.readPrivate),
        tool('contacts', 'personal', ToolRisk.readPrivate),
        tool('camera', 'camera', ToolRisk.readPrivate),
        tool('mcp_notion_search', 'mcp-notion', ToolRisk.readPrivate),
      ],
    );
  }

  void _fillServices(FakeThisPhone phone) {
    phone.channels
      ..put(
        ChannelView(
          id: 'telegram',
          name: 'Telegram',
          isConfigured: true,
          isEnabled: true,
          state: 'connected',
          accountName: '@molty_bot',
          lastActivityAt: now.subtract(const Duration(hours: 5)),
          pendingPairings: 1,
        ),
      )
      ..put(
        ChannelView(
          id: 'slack',
          name: 'Slack',
          isConfigured: true,
          isEnabled: true,
          state: 'needs_attention',
          detail: shownText(
            'Slack has ended the access of this app.',
            (say) => say('The messenger does not accept the sign-in any more.'),
          ),
        ),
      )
      ..requests.value = [
        SenderRequest(
          id: 'sender-1',
          channel: 'telegram',
          senderId: '5521007',
          code: 'K7Q2',
          senderName: 'Ben',
          preview: 'Hi, is this the lobster? Ana gave me the address.',
          createdAt: now.subtract(const Duration(minutes: 41)),
        ),
      ];
    phone.mail.all.value = [
      MailAccount(
        id: 'ana-gmail-com',
        address: 'ana@gmail.com',
        name: 'Ana',
        imap: MailServer.at('imap.gmail.com', 993),
        smtp: MailServer.at('smtp.gmail.com', 465),
        hasPassword: true,
      ),
      MailAccount(
        id: 'ana-example-com',
        address: 'ana@example.com',
        imap: MailServer.at('imap.example.com', 993),
        smtp: MailServer.at('smtp.example.com', 587),
        hasPassword: true,
        fault: const MailFault(
          MailProblem.signInRefused,
          says: 'Authentication failed.',
          host: 'imap.example.com',
        ),
      ),
    ];
    phone.services.tools['notion'] = const [
      ToolDescriptor(
        name: 'mcp_notion_search',
        description: 'Search all pages.',
        parameters: {'type': 'object'},
        toolset: 'mcp-notion',
        risk: ToolRisk.readPrivate,
      ),
    ];
    phone.services.all.value = [
      McpServer(
        name: 'notion',
        url: Uri.https('mcp.notion.example', '/mcp'),
        hasCredential: true,
        state: McpConnectionState.ready,
        toolCount: 14,
      ),
      McpServer(
        name: 'home',
        url: Uri.http('192.168.1.20:8123', '/mcp'),
        hasCredential: true,
        state: McpConnectionState.needsLogin,
        error: shownText(
          'The key was not accepted.',
          (say) => say('The server asks to sign in.'),
        ),
      ),
    ];
  }

  void _fillConnections(FakeConnections connections) {
    final address = LocalAddress(
      address: InternetAddress('192.168.1.34'),
      interface: 'wlan0',
    );
    connections
      ..status.value = GatewayStatus(
        reach: GatewayReach.network,
        networks: [address],
        ports: const [
          PortStatus(
            use: GatewayPort.hermes,
            port: 9120,
            addresses: ['127.0.0.1', '192.168.1.34'],
          ),
          PortStatus(
            use: GatewayPort.openClaw,
            port: 18789,
            addresses: ['127.0.0.1', '192.168.1.34'],
          ),
        ],
      )
      ..clients.value = [
        ClientRecord(
          id: 'client-1',
          kind: ClientKind.login,
          label: 'Hermes Desktop',
          createdAt: now.subtract(const Duration(days: 12)),
          lastUsedAt: now.subtract(const Duration(minutes: 3)),
          address: '192.168.1.12',
          app: 'hermes-desktop 1.0.6',
          canApprove: true,
          canAdminister: false,
        ),
        ClientRecord(
          id: 'client-2',
          kind: ClientKind.device,
          label: 'iPad',
          createdAt: now.subtract(const Duration(days: 40)),
          lastUsedAt: now.subtract(const Duration(days: 6)),
          address: '192.168.1.30',
          app: 'openclaw-ios 2026.12.21',
          canApprove: true,
          canAdminister: true,
        ),
        ClientRecord(
          id: 'client-3',
          kind: ClientKind.peerKey,
          label: 'Vera on Studio Mac',
          createdAt: now.subtract(const Duration(days: 2)),
          canApprove: false,
          canAdminister: false,
        ),
      ]
      ..online.value = {'client-1'}
      ..signIns.value = [
        SignInRequest(
          id: 'sign-in-1',
          address: '192.168.1.12',
          browser: 'Firefox on macOS',
          choices: const ['27', '64', '81'],
          createdAt: now.subtract(const Duration(seconds: 20)),
          expiresAt: now.add(const Duration(minutes: 4)),
        ),
      ];
  }
}
