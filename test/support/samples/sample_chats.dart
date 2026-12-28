import 'package:clock/clock.dart';
import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';

/// The chats of the samples, from the point of view of the agent's machine.
final class SampleChats {
  SampleChats(this.now);

  final DateTime now;

  DateTime ago({int days = 0, int hours = 0, int minutes = 0}) =>
      now.subtract(Duration(days: days, hours: hours, minutes: minutes));

  static const pdf = FakeFile(
    id: 'lease',
    name: 'Lease 2026.pdf',
    mimeType: 'application/pdf',
    size: 482113,
  );

  static const sheet = FakeFile(
    id: 'budget',
    name: 'Lisbon budget.xlsx',
    mimeType:
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    size: 18342,
  );

  /// Everything a finished turn can show: thoughts, steps, a helper, a table,
  /// code, a file and a to-do list.
  List<TimelineItem> trip() => [
    UserMessage(
      id: 'u1',
      at: ago(days: 1, hours: 2, minutes: 12),
      text:
          'We have four days in Lisbon in May. Can you plan it so that we '
          "don't run from one sight to the next?",
      canEdit: true,
    ),
    Work(
      id: 'w1',
      at: ago(days: 1, hours: 2, minutes: 11),
      duration: const Duration(minutes: 1, seconds: 48),
      entries: const [
        Thought(
          id: 't1',
          text:
              'They want a slow pace. One neighborhood per half day, and a '
              'free afternoon.',
          duration: Duration(seconds: 6),
        ),
        ToolStep(
          id: 's1',
          tool: 'web_search',
          arguments: {'query': 'Lisbon in May weather opening hours'},
          target: 'Lisbon in May weather opening hours',
          duration: Duration(seconds: 2),
          summary: '8 results',
        ),
        ToolStep(
          id: 's2',
          tool: 'calendar',
          arguments: {'action': 'list', 'from': '2026-05-01'},
          duration: Duration(milliseconds: 180),
          summary: 'Free from May 14 to May 17',
          isParallel: true,
        ),
        Helper(
          id: 'h1',
          goal: 'Find three quiet restaurants near Alfama',
          state: StepState.done,
          stepCount: 7,
          duration: Duration(seconds: 58),
          summary: 'Three places, two of them take reservations.',
        ),
        ToolStep(
          id: 's3',
          tool: 'write_file',
          arguments: {'path': 'trips/lisbon.md'},
          target: 'trips/lisbon.md',
          duration: Duration(milliseconds: 90),
          diff:
              '--- /dev/null\n+++ b/trips/lisbon.md\n@@ -0,0 +1,3 @@\n'
              '+# Lisbon\n+Thursday: Alfama\n+Friday: Belém\n',
        ),
      ],
    ),
    AgentReply(
      id: 'a1',
      at: ago(days: 1, hours: 2, minutes: 9),
      text:
          'Four days, one neighborhood at a time. The afternoon of the third '
          'day is free.\n\n'
          '| Day | Morning | Afternoon |\n|---|---|---|\n'
          '| Thu | Alfama on foot | Fado Museum |\n'
          '| Fri | Belém | River and pastéis |\n'
          '| Sat | Tile Museum | Free |\n'
          '| Sun | Sintra | Train back at 17:40 |\n\n'
          'Two things to decide:\n\n'
          '1. **Sintra** needs tickets in advance.\n'
          '2. The *Tile Museum* is closed on Mondays, so I put it on Saturday.\n',
      files: const [sheet],
    ),
    TodoList(
      id: 'todo',
      at: ago(days: 1, hours: 2, minutes: 9),
      entries: const [
        TodoEntry(text: 'Find dates that work', state: TodoState.done),
        TodoEntry(text: 'Plan the days', state: TodoState.done),
        TodoEntry(text: 'Book Sintra', state: TodoState.active),
        TodoEntry(text: 'Reserve a table for Friday'),
      ],
    ),
    UserMessage(
      id: 'u2',
      at: ago(hours: 1, minutes: 4),
      text: 'Lovely. Book Sintra for the four of us.',
      canEdit: true,
    ),
    AgentReply(
      id: 'a2',
      at: ago(hours: 1, minutes: 3),
      text:
          'The first entry with free places is **9:30 on Sunday**, €14 each. '
          'I have put the page in the order form up to the payment, which is '
          'yours to make.',
    ),
  ];

  /// A chat that waits for a permission.
  List<TimelineItem> dentist(Ask ask) => [
    UserMessage(
      id: 'u1',
      at: ago(minutes: 7),
      text: 'Put the dentist into my calendar, Friday at 9, takes an hour.',
      canEdit: true,
    ),
    Work(
      id: 'w1',
      at: ago(minutes: 7),
      isRunning: true,
      waitsFor: const WorkPause(WorkPauseReason.user),
      entries: const [
        ToolStep(
          id: 's1',
          tool: 'calendar',
          arguments: {'action': 'list', 'from': '2026-03-20'},
          duration: Duration(milliseconds: 140),
          summary: 'Nothing before 11:00',
        ),
        ToolStep(
          id: 's2',
          tool: 'calendar',
          arguments: {'action': 'create', 'title': 'Dentist'},
          target: 'Dentist',
          state: StepState.running,
        ),
      ],
    ),
    AskItem(id: ask.id, at: ago(minutes: 6), ask: ask),
  ];

  List<TimelineItem> lease() => [
    UserMessage(
      id: 'u1',
      at: ago(hours: 3),
      text: 'What does it say about pets?',
      files: const [pdf],
      canEdit: true,
    ),
    AgentReply(
      id: 'a1',
      at: ago(hours: 3),
      text:
          'Section 8 allows **one cat or one small dog**, up to 10 kg. You '
          'have to tell the landlord in writing within 14 days.\n\n'
          '> § 8 (2) Keeping one domestic cat or one dog not exceeding 10 kg '
          'requires notice in text form.\n',
    ),
  ];

  List<TimelineItem> dinner(Ask ask) => [
    UserMessage(
      id: 'u1',
      at: ago(minutes: 24),
      text: 'Dinner for six on Saturday, something that can wait in the oven.',
      canEdit: true,
    ),
    AskItem(id: ask.id, at: ago(minutes: 23), ask: ask),
  ];

  /// A turn that is still going on.
  List<TimelineItem> heatPumps() => [
    UserMessage(
      id: 'u1',
      at: ago(minutes: 2),
      text: 'Compare heat pumps for a house from 1978, 140 m².',
      canEdit: true,
    ),
    Work(
      id: 'w1',
      at: ago(minutes: 2),
      isRunning: true,
      entries: [
        const ToolStep(
          id: 's1',
          tool: 'web_search',
          arguments: {'query': 'heat pump old house 140 m2 test 2026'},
          target: 'heat pump old house 140 m2 test 2026',
          duration: Duration(seconds: 3),
          summary: '10 results',
        ),
        const Helper(
          id: 'h1',
          goal: 'Collect noise levels and prices',
          activity: 'Reading a data sheet',
          stepCount: 4,
        ),
        ToolStep(
          id: 's2',
          tool: 'web_extract',
          arguments: const {'url': 'https://www.test.example/heat-pumps'},
          target: 'test.example/heat-pumps',
          state: StepState.running,
          // Counted while it is on the screen, by a clock that no test sets.
          startedAt: clock.now().subtract(const Duration(seconds: 12)),
        ),
      ],
    ),
  ];

  List<TimelineItem> build(Ask ask) => [
    UserMessage(
      id: 'u1',
      at: ago(minutes: 31),
      text: 'The nightly build is red. Can you have a look?',
      canEdit: true,
    ),
    Work(
      id: 'w1',
      at: ago(minutes: 31),
      isRunning: true,
      waitsFor: const WorkPause(WorkPauseReason.user),
      entries: const [
        ToolStep(
          id: 's1',
          tool: 'terminal',
          arguments: {'command': 'make test'},
          target: 'make test',
          state: StepState.failed,
          duration: Duration(minutes: 2, seconds: 4),
          output:
              'FAIL  tests/test_dates.py::test_leap_year\n'
              'AssertionError: 2026-02-28 != 2026-03-01\n'
              '1 failed, 418 passed in 121.7 s\n',
        ),
        ToolStep(
          id: 's2',
          tool: 'patch',
          arguments: {'path': 'src/dates.py'},
          target: 'src/dates.py',
          duration: Duration(milliseconds: 300),
          diff:
              '--- a/src/dates.py\n+++ b/src/dates.py\n'
              '@@ -14,3 +14,3 @@ def next_day(day):\n'
              ' def next_day(day):\n'
              '-    return day.replace(day=day.day + 1)\n'
              '+    return day + timedelta(days=1)\n',
        ),
      ],
    ),
    AskItem(id: ask.id, at: ago(minutes: 26), ask: ask),
  ];

  List<TimelineItem> telegram() => [
    UserMessage(
      id: 'u1',
      at: ago(hours: 5),
      text: 'Hi Molty, when does the pool open on Sunday?',
      author: 'Ben',
      origin: 'telegram',
    ),
    AgentReply(
      id: 'a1',
      at: ago(hours: 5),
      text: 'At 9, and it closes at 18:00.',
    ),
  ];
}
