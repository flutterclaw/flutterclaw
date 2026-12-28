import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:flutterclaw/app/services/lending_desk.dart';

import 'app_harness.dart';

export 'samples/sample_asks.dart';
export 'samples/sample_chats.dart';
export 'samples/sample_phone.dart';
export 'samples/sample_routines.dart';

/// A life with agents, the same in the tests and pictures of all screens.
///
/// This phone has Molty (`default`), Nova and Otto. "Studio Mac" runs Hermes with
/// Vera (`default`) and Rune; "Home server" runs OpenClaw with Pico (`main`).
///
/// Add what a screen needs and does not find; do not change what is there.
extension SampleWorld on TestApp {
  void fillWithSamples() {
    fillPhone();
    fillOthers();
  }

  FakeMachine get studio => fleet.find('studio')!;

  FakeMachine get server => fleet.find('server')!;

  /// The chat with the title [title], on any machine.
  FakeChat chatNamed(String title) =>
      [for (final machine in fleet.machines.value) ...machine.allChats]
          .firstWhere((chat) => chat.details.value.title == title);

  /// This phone only.
  void fillPhone() {
    SamplePhone(now).fill(thisPhone);
    final chats = SampleChats(now);
    machine.agents.all.value = [
      for (final agent in SamplePhone.agents)
        AgentSummary(
          machineId: machine.id,
          id: agent.id,
          name: agent.name,
          emoji: agent.emoji,
          description: agent.description,
          model: agent.model?.model ?? 'claude-sonnet-5-6',
          isDefault: agent.isDefault,
        ),
    ];
    machine.addChat(
      chatId: 'lisbon',
      title: 'Trip to Lisbon',
      items: chats.trip(),
      lastActiveAt: chats.ago(hours: 1, minutes: 3),
      isPinned: true,
      details: (details) => _with(details, used: 48200),
    );
    machine.addChat(
      agentId: 'nova',
      chatId: 'heat-pumps',
      title: 'Compare heat pumps',
      items: chats.heatPumps(),
      lastActiveAt: chats.ago(minutes: 1),
      details: (details) =>
          _with(details, used: 21000, runningSince: chats.ago(minutes: 2)),
    );
    machine.addChat(
      agentId: 'nova',
      chatId: 'lease',
      title: 'What the lease says about pets',
      items: chats.lease(),
      lastActiveAt: chats.ago(hours: 3),
      isUnread: true,
    );
    machine.addChat(
      chatId: 'telegram-ben',
      title: 'Ben',
      items: chats.telegram(),
      origin: ChatOrigin.channel,
      channel: 'telegram',
      lastActiveAt: chats.ago(hours: 5),
      details: (details) => _with(details, isReadOnly: true),
    );
    machine.addChat(
      chatId: 'old-laptop',
      title: 'What to do with the old laptop',
      items: chats.lease(),
      lastActiveAt: chats.ago(days: 34),
      isArchived: true,
    );

    final dentist = machine.addChat(
      chatId: 'dentist',
      title: 'Dentist on Friday',
      lastActiveAt: chats.ago(minutes: 6),
      details: (details) => _with(details, runningSince: chats.ago(minutes: 7)),
    );
    final calendar = calendarAsk(dentist.ref, now);
    dentist.show(_current(chats.dentist(calendar)));
    machine.addAsk(calendar);

    final dinner = machine.addChat(
      agentId: 'otto',
      chatId: 'dinner',
      title: 'Dinner for six',
      lastActiveAt: chats.ago(minutes: 23),
      details: (details) =>
          _with(details, runningSince: chats.ago(minutes: 24)),
    );
    final question = dinnerAsk(dinner.ref, now);
    dinner.show(_current(chats.dinner(question)));
    machine.addAsk(question);

    if (machine.routines case final FakeRoutineBook book) {
      SampleRoutines(now).fillPhone(book);
    }
  }

  /// Studio Mac and Home server.
  void fillOthers() {
    final chats = SampleChats(now);
    final routines = SampleRoutines(now);
    final studio = FakeMachine(
      agents: const [
        AgentSummary(
          machineId: 'studio',
          id: 'default',
          name: 'Vera',
          emoji: '🪴',
          description: 'Runs the household books',
          model: 'anthropic/claude-sonnet-5-6',
          isDefault: true,
        ),
        AgentSummary(
          machineId: 'studio',
          id: 'rune',
          name: 'Rune',
          emoji: '🔧',
          description: 'Writes and repairs code',
          model: 'anthropic/claude-sonnet-5-6',
        ),
      ],
      routines: routines.ofStudio(),
      skills: const [
        SkillSummary(
          id: 'github-review',
          name: 'github-review',
          description: 'Reviews pull requests',
          category: 'Development',
        ),
        SkillSummary(
          id: 'pdf-tools',
          name: 'pdf-tools',
          description: 'Splits, joins and fills in PDFs',
          category: 'Office',
          isEnabled: false,
          missing: [SkillLack(SkillLackKind.program, 'qpdf')],
        ),
      ],
    );
    if (studio.routines case final FakeRoutineBook book) {
      routines.addRunsOfStudio(book);
    }
    fleet.add(studio);
    final build = studio.addChat(
      agentId: 'rune',
      chatId: 'nightly-build',
      title: 'Fix the nightly build',
      lastActiveAt: chats.ago(minutes: 26),
      details: (details) =>
          _with(details, used: 88000, runningSince: chats.ago(minutes: 31)),
    );
    final push = pushAsk(build.ref, now);
    build.show(_current(chats.build(push)));
    studio
      ..addAsk(push)
      ..addChat(
        chatId: 'books',
        title: 'Numbers for the first quarter',
        items: chats.lease(),
        origin: ChatOrigin.terminal,
        lastActiveAt: chats.ago(days: 2),
      );

    fleet.add(
      FakeMachine(
        id: 'server',
        kind: MachineKind.openClaw,
        name: 'Home server',
        version: '2026.12.21',
        abilities: {...Ability.values}
          ..removeAll([Ability.edit, Ability.branch, Ability.queue]),
        agents: const [
          AgentSummary(
            machineId: 'server',
            id: 'main',
            name: 'Pico',
            emoji: '🐚',
            description: 'Looks after the house',
            model: 'anthropic/claude-haiku-5-5',
            isDefault: true,
          ),
        ],
        routines: const [],
        skills: const [],
      )..addChat(
        chatId: 'agent:main:app:lights',
        title: 'Lights in the garden',
        items: chats.lease(),
        lastActiveAt: chats.ago(days: 1),
      ),
    );
  }

  /// Vera on Studio Mac wants to see the calendar of this phone.
  Future<LendingAnswer> addLending([CancelToken? cancel]) => lending.ask(
    LendingRequest(
      borrower: const Borrower('studio', 'default'),
      action: LentAction.readEvents,
      from: now,
      to: now.add(const Duration(days: 7)),
      chatId: 'books',
    ),
    cancel ?? CancelToken(),
  );
}

Timeline _current(List<TimelineItem> items) =>
    Timeline(items: items, state: TimelineState.current);

ChatDetails _with(
  ChatDetails details, {
  int? used,
  DateTime? runningSince,
  bool isReadOnly = false,
}) => ChatDetails(
  agent: details.agent,
  ref: details.ref,
  title: details.title,
  modelId: 'anthropic/claude-sonnet-5-6',
  modelName: 'Claude Sonnet 5.6',
  effort: 'medium',
  contextUsed: used,
  contextLimit: used == null ? null : 200000,
  isRunning: runningSince != null,
  runningSince: runningSince,
  isReadOnly: isReadOnly,
);
