import 'package:fc_core/fc_core.dart';
import 'package:fc_core/testing.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/cron/cron_outcome.dart';
import 'package:fc_runtime/src/services/cron/cron_result.dart';
import 'package:fc_runtime/src/services/shared/text.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/fixture.dart';

const Principal _contact = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
);

/// Whatever the services say to people comes from the phrases.
void main() {
  final say = markedPhrases();

  void expectSaid(
    String? text, {
    String? where,
    Iterable<String> values = const [],
  }) {
    if (text == null) return;
    // What people type is the same in every language.
    final typed = text.replaceAll(
      RegExp(r'(?<!\w)/(cron remove \w+|model \S+ --exact|[a-z][\w-]*)'),
      '',
    );
    expect(unmarked(typed, values: values), isEmpty, reason: '$where: $text');
  }

  group('commands', () {
    late Fixture f;
    late SessionRecord session;
    setUp(() async {
      f = Fixture.create(host: FakeHost()..phrases = say);
      await f.models.connect('fake', apiKey: 'key');
      session = await f.sessions.create(
        const NewSession(requestId: 's', title: 'Ταξίδι'),
        by: Principal.owner,
      );
    });

    Future<void> run(String line, {Principal by = Principal.owner}) async {
      final outcome = await f.commands.run(session.id, line, by: by);
      final text = switch (outcome) {
        CommandReply(:final text) => text,
        CommandPrompt(:final notice) => notice,
        CommandSession(:final text) => text,
        CommandUnknown() => null,
      };
      expectSaid(
        text,
        where: line,
        values: [
          line.split(' ').skip(1).join(' '),
          for (final session
              in f.sessions.list(const SessionQuery()).sessions) ...[
            session.id,
            ?session.title,
          ],
          'fake/fake-model',
          'fake/other',
          ...ReasoningEffort.values.map((effort) => effort.name),
          ...ApprovalMode.values.map((mode) => mode.name),
          for (final tool in f.kernel.tools.toolsets) tool.id,
          'read_file', 'write_file', 'web_search', 'calendar_list', //
          'FlutterClaw', 'default', 'telegram',
          // What the model says to /btw.
          'ok',
          ...f.cron.jobs().map((job) => job.id),
          ...f.kernel.skills.installed('default').map((s) => s.name),
          'enable',
          for (final skill in f.kernel.skills.installed('default')) ...[
            skill.name,
            // Lists show the beginning.
            for (final length in [80, 100])
              shorten(oneLine(skill.description), length),
          ],
        ],
      );
    }

    test('are listed in the language of the user', () {
      final infos = f.commands.commandsFor(Principal.owner);
      expect(infos.length, greaterThan(30));
      for (final info in infos) {
        if (info.category == 'Skills') continue;
        expectSaid(info.description, where: info.name);
        // Of these, only the values are words.
        if (info.arguments.startsWith('[none |')) continue;
        expectSaid(
          info.arguments,
          where: info.name,
          values: ['manual', 'smart', 'on', 'off', 'always', 'session', 'full'],
        );
      }
    });

    test('follow a change of the language', () {
      String help() => f.commands
          .commandsFor(Principal.owner)
          .singleWhere((info) => info.name == 'help')
          .description;
      expect(help(), '⟦Show the commands⟧');
      f.host.phrases = const Phrases(
        language: 'de',
        translations: {'Show the commands': 'Zeigt die Befehle'},
      );
      expect(help(), 'Zeigt die Befehle');
    });

    test('answer in the language of the user', () async {
      for (final by in [Principal.owner, _contact]) {
        for (final info in f.commands.commandsFor(Principal.owner)) {
          if (info.category == 'Skills') continue;
          for (final rest in ['', ' ω', ' 3', ' list', ' reset', ' enable ω']) {
            // The model answers these.
            await run('/${info.name}$rest', by: by);
          }
        }
      }
    });

    test('answer in it with something to show', () async {
      for (final (role, text) in [('user', 'Ναι'), ('assistant', 'Όχι')]) {
        f.kernel.store.messages.append(
          session.id,
          MessageDraft(role: role, text: text, at: f.clock.now()),
        );
      }
      f.interactions.prompts.add(
        ApprovalPrompt(
          id: 'p',
          sessionId: session.id,
          agentId: 'default',
          generation: 1,
          createdAt: f.clock.now(),
          toolName: 'shell',
          action: 'Δράση',
          explanation: '',
          risk: ToolRisk.sandbox,
          choices: const [ApprovalChoice.once, ApprovalChoice.deny],
        ),
      );
      for (final line in [
        ...['/loop 30m Έλεγχος', '/cron', '/status', '/usage', '/approve'],
        ...['/model fake/fake-model', '/model reset', '/reasoning high'],
        ...['/approvals manual', '/approvals smart', '/approvals off'],
        ...['/queue πρώτο', '/queue', '/queue rm 1', '/undo', '/retry'],
        ...['/title Νέο', '/title', '/branch', '/resume', '/compress'],
        ...['/help model', '/help', '/new'],
      ]) {
        await run(line);
      }
      final job = f.cron.jobs().single;
      for (final verb in ['pause', 'resume', 'stop', 'run', 'remove']) {
        await run('/cron $verb ${job.id}');
      }
    });

    test('explain what the runtime refuses', () async {
      for (final reason in RefusalReason.values) {
        f.sessions.refusal = RuntimeRefusal(reason, detail: 'λεπτομέρεια');
        await run('/new');
      }
    });
  });

  test('every trouble of a model has its sentence', () {
    for (final failure in LlmFailure.values) {
      final error = LlmException(failure, 'λεπτομέρεια');
      expectSaid(modelTrouble(error, say), where: failure.name);
      expect(modelTrouble(error, const Phrases()), isNotEmpty);
    }
    final now = DateTime.utc(2027, 1, 4, 22);
    for (final failure in [LlmFailure.rateLimit, LlmFailure.billing]) {
      final error = withLimitEnd(
        LlmException(failure, '', retryAfter: const Duration(hours: 1)),
        now,
      );
      final time = (now: now, zone: 'Europe/Berlin');
      expectSaid(modelTrouble(error, say, time: time), where: failure.name);
      // It is midnight there, and no longer the same day.
      expect(
        modelTrouble(error, const Phrases(), time: time),
        contains('until Tue 5 Jan 2027, 00:00.'),
      );
      // When it is over, nothing is said about it.
      expect(
        modelTrouble(
          error,
          const Phrases(),
          time: (now: now.add(const Duration(hours: 2)), zone: null),
        ),
        modelTrouble(LlmException(failure, ''), const Phrases()),
      );
    }
    final ofPhone = {
      for (final code in const [
        phoneModelNoneCode,
        phoneModelOffCode,
        phoneModelMissingCode,
        phoneModelLoadingCode,
        phoneModelBackgroundCode,
      ])
        modelTrouble(
          LlmException(LlmFailure.notConfigured, 'λεπτομέρεια', code: code),
          say,
        ),
    };
    expect(ofPhone, hasLength(5));
    for (final text in ofPhone) {
      expectSaid(text);
    }
  });

  test('a stored trouble is said in the language of today', () {
    MessageRecord row(JsonMap data) => MessageRecord(
      id: 1,
      sessionId: 's',
      role: 'assistant',
      text: 'λεπτομέρεια',
      at: DateTime.utc(2027),
      displayKind: 'failed_turn',
      displayData: data,
    );
    for (final data in [
      {'failure': 'billing'},
      {'failure': 'interrupted'},
      {'failure': 'interrupted', 'cause': 'thermal'},
      {'failure': 'of a later version'},
      const <String, Object?>{},
    ]) {
      expectSaid(storedTrouble(row(data), say), where: '$data');
    }
  });

  test('a routine says why it waits or has failed', () {
    expectSaid(CronResult.stopped(say).error);
    final now = DateTime.utc(2027);
    CronJob job(CronSchedule schedule) => CronJob(
      id: 'j',
      agentId: 'default',
      name: 'Ω',
      prompt: 'Ω',
      schedule: schedule,
      createdAt: now,
    );
    for (final status in [CronResult.failed, CronResult.interrupted]) {
      for (final schedule in [
        RunOnce(now),
        const RunEvery(Duration(hours: 1)),
      ]) {
        final settled = settleJob(
          job(schedule),
          CronRun(id: 'r', jobId: 'j', scheduledFor: now, status: status),
          CronResult(status),
          streak: maxCronFailures,
          now: now,
          say: say,
        );
        expectSaid(settled.pauseReason, where: '$status $schedule');
      }
    }
  });
}
