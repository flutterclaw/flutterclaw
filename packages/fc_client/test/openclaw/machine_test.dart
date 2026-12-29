import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/routines.dart';
import 'package:fc_client/src/api/skills.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/openclaw/openclaw_routine_mapping.dart';
import 'package:fc_client/src/routines/by_hand.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' show CronJob;
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/rig.dart';

const key = 'agent:main:main';

void main() {
  late Rig rig;

  JsonMap session(
    String key, {
    int at = 1000,
    bool pinned = false,
    String? title,
  }) => {
    'key': key,
    'sessionId': 's-$key',
    'agentId': 'main',
    'displayName': title ?? key,
    'lastMessagePreview': '**bold** words\nand more',
    'updatedAt': at,
    'pinned': pinned,
  };

  setUp(() async {
    rig = Rig();
    rig.sessions[key] = session(key, at: 3000, title: 'Main');
    rig.gateway.methods['sessions.search'] = (p, _) => {
      'results': [
        if (p['query'] == 'needle')
          {'sessionKey': key, 'snippet': 'the needle is here'},
      ],
    };
    await rig.signIn();
  });

  Future<void> loaded(bool Function() condition) async {
    await rig.until(condition);
    await settle();
  }

  group('asks', () {
    Map<String, Object?> approval() {
      final now = rig.gateway.nowMs;
      return {
        'id': 'ap-1',
        'createdAtMs': now,
        'expiresAtMs': now + 600000,
        'request': {
          'command': 'rm -rf build',
          'host': 'gateway',
          'allowedDecisions': ['allow-once', 'deny'],
          'sessionKey': key,
          'agentId': 'main',
          'runId': 'r1',
        },
      };
    }

    test('are on the machine and in the chat, and can be answered', () async {
      final chat = rig.machine.openChat('main', key);
      await loaded(() => chat.timeline.value.state == TimelineState.current);
      await rig.event('exec.approval.requested', approval());
      final ask = rig.machine.asks.value.single as ApprovalAsk;
      expect(ask.action, 'rm -rf build');
      expect(ask.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
      expect(ask.chat.chatId, key);
      final open = chat.timeline.value.items.whereType<AskItem>().single;
      expect(open.state, isA<AskOpen>());
      expect(open.id, 'a:ap-1');

      final outcome = await chat.decide(ask, ApprovalChoice.once);
      expect(outcome, AskOutcome.accepted);
      expect(rig.requests('exec.approval.resolve').single, {
        'id': 'ap-1',
        'decision': 'allow-once',
      });
      await settle();
      expect(rig.machine.asks.value, isEmpty);
      final answered = chat.timeline.value.items.whereType<AskItem>().single;
      expect((answered.state as AskAnswered).choice, ApprovalChoice.once);
      expect(
        await rig.machine.decide(ask, ApprovalChoice.once),
        AskOutcome.tooLate,
      );
    });

    test('show who answered elsewhere', () async {
      final chat = rig.machine.openChat('main', key);
      await loaded(() => chat.timeline.value.state == TimelineState.current);
      await rig.event('exec.approval.requested', approval());
      await rig.event('exec.approval.resolved', {
        'id': 'ap-1',
        'decision': 'deny',
        'resolvedBy': 'Laptop',
      });
      await settle();
      final item = chat.timeline.value.items.whereType<AskItem>().single;
      final state = item.state as AskAnswered;
      expect(state.choice, ApprovalChoice.deny);
      expect(state.by, 'Laptop');
      expect(rig.machine.asks.value, isEmpty);
    });

    test('fail at once without a connection', () async {
      await rig.event('exec.approval.requested', approval());
      final ask = rig.machine.asks.value.single as ApprovalAsk;
      rig.gateway.isDown = true;
      await rig.operator.close(1006);
      await settle();
      await expectLater(
        rig.machine.decide(ask, ApprovalChoice.once),
        throwsA(
          isA<Trouble>().having((t) => t.kind, 'kind', TroubleKind.unreachable),
        ),
      );
    });
  });

  group('the list of chats', () {
    test('is remembered first, then loaded and kept in order', () async {
      rig.sessions.addAll({
        'agent:main:dashboard:a': session('agent:main:dashboard:a', at: 9000),
        'agent:main:dashboard:b': session(
          'agent:main:dashboard:b',
          at: 1,
          pinned: true,
        ),
        'agent:main:cron:job': session('agent:main:cron:job', at: 99999),
        'agent:main:telegram:direct:1': session(
          'agent:main:telegram:direct:1',
          at: 2000,
        ),
      });
      final feed = rig.machine.chats(const ChatFilter());
      await loaded(
        () => !feed.state.value.isFromCache && !feed.state.value.isLoading,
      );
      final chats = feed.state.value.chats;
      expect(chats.map((c) => c.ref.chatId), [
        'agent:main:dashboard:b',
        'agent:main:dashboard:a',
        key,
        'agent:main:telegram:direct:1',
      ]);
      expect(chats.last.origin, ChatOrigin.channel);
      expect(chats.last.channel, 'telegram');
      expect(chats.first.preview, 'bold words and more');

      var changes = 0;
      feed.state.changes.listen((_) => changes++);
      await rig.event('sessions.changed', {
        'sessionKey': key,
        'reason': 'patch',
        'session': session(key, at: 3000, title: 'Main'),
      });
      expect(changes, 0, reason: 'nothing visible changed');
      await rig.event('sessions.changed', {
        'sessionKey': key,
        'reason': 'delete',
      });
      expect(
        feed.state.value.chats.map((c) => c.ref.chatId),
        isNot(contains(key)),
      );
      feed.close();

      await rig.machine.rest();
      final again = rig.machine.chats(const ChatFilter());
      expect(again.state.value.isFromCache, isTrue);
      expect(again.state.value.chats, isNotEmpty);
      again.close();
    });

    test('is loaded also while a chat or another list is open', () async {
      final chat = rig.machine.openChat('main', key);
      await loaded(() => chat.timeline.value.state == TimelineState.current);
      final feed = rig.machine.chats(const ChatFilter());
      await loaded(() => !feed.state.value.isFromCache);
      expect(feed.state.value.chats.single.ref.chatId, key);
      expect(feed.state.value.isLoading, isFalse);
      final found = rig.machine.chats(const ChatFilter(query: 'needle'));
      await loaded(() => !found.state.value.isFromCache);
      expect(found.state.value.chats.single.ref.chatId, key);
      expect(rig.requests('sessions.list').last['search'], 'needle');
    });

    test('says which chats ended in a failure, and when', () async {
      final feed = rig.machine.chats(const ChatFilter());
      await loaded(() => !feed.state.value.isFromCache);
      Future<DateTime?> after(JsonMap facts) async {
        await rig.event('sessions.changed', {
          'sessionKey': key,
          'reason': 'patch',
          'session': {...session(key, at: 3000, title: 'Main'), ...facts},
        });
        return feed.state.value.chats
            .firstWhere((chat) => chat.ref.chatId == key)
            .failedAt;
      }

      expect(
        await after({'status': 'failed', 'endedAt': 2500}),
        DateTime.fromMillisecondsSinceEpoch(2500, isUtc: true),
      );
      expect(await after({'status': 'failed', 'hasActiveRun': true}), isNull);
      expect(await after({'status': 'timeout', 'endedAt': 2600}), isNotNull);
      expect(await after({'status': 'killed', 'endedAt': 2700}), isNull);
      expect(await after({'status': 'done', 'endedAt': 2800}), isNull);
    });

    test('has the chats that only this phone knows', () async {
      rig.outbox.sender = null;
      final chat = rig.machine.newChat('main');
      await rig.machine.rest();
      chat.send(const ChatMessage(text: 'not yet'));
      final feed = rig.machine.chats(const ChatFilter());
      expect(feed.state.value.chats.first.preview, 'not yet');
      expect(feed.state.value.chats.first.ref.chatId, startsWith('new:'));
    });

    test('searches titles and messages', () async {
      rig.sessions['agent:main:dashboard:x'] = session(
        'agent:main:dashboard:x',
      );
      rig.gateway.methods['sessions.list'] = (p, _) => {
        'sessions': <JsonMap>[],
      };
      final feed = rig.machine.chats(const ChatFilter(query: 'needle'));
      await loaded(() => feed.state.value.chats.isNotEmpty);
      expect(feed.state.value.chats.single.preview, 'the needle is here');
      expect(rig.requests('sessions.list').last['search'], 'needle');
    });

    test('changes chats on the gateway', () async {
      const ref = ChatRef(machineId: 'm1', agentId: 'main', chatId: key);
      await rig.machine.rename(ref, 'New name');
      await rig.machine.setPinned(ref, pinned: true);
      await rig.machine.setArchived(ref, archived: true);
      await rig.machine.setUnread(ref, unread: true);
      await rig.machine.delete(ref);
      final patches = rig.requests('sessions.patch');
      expect(patches[0]['label'], 'New name');
      expect(patches[1]['pinned'], true);
      expect(patches[2], containsPair('expectedSessionId', 's-$key'));
      expect(patches[3]['unread'], true);
      expect(rig.requests('sessions.delete').single['key'], key);
    });

    test('exports a chat as text', () async {
      rig.transcripts[key] = [
        {'role': 'user', 'content': 'question'},
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'answer'},
          ],
        },
      ];
      final export = await rig.machine.export(
        const ChatRef(machineId: 'm1', agentId: 'main', chatId: key),
      );
      expect(export.fileName, 'Main.md');
      expect(export.content, contains('## You\n\nquestion'));
      expect(export.content, contains('## Agent\n\nanswer'));
    });
  });

  group('routines', () {
    final job = <String, Object?>{
      'id': 'j1',
      'name': 'Morning',
      'agentId': 'main',
      'enabled': true,
      'schedule': {'kind': 'cron', 'expr': '0 8 * * *', 'tz': 'Europe/Madrid'},
      'payload': {
        'kind': 'agentTurn',
        'message': 'brief me',
        'thinking': 'high',
      },
      'sessionTarget': 'isolated',
      'delivery': {'mode': 'none'},
    };

    setUp(() async {
      rig.gateway.methods.addAll({
        'cron.list': (p, _) => {
          'jobs': [job],
        },
        'cron.add': (p, _) => job,
        'cron.update': (p, _) => <String, Object?>{},
      });
      rig.operator.close(1012).ignore();
      await rig.time.advance(const Duration(seconds: 2));
    });

    test('why a job that is due has not started', () {
      RoutineWaitKind? waiting(String? reason) => routineOf(
        CronJob.fromJson({
          ...job,
          'state': {
            if (reason != null) 'admissionDeferred': {'reason': reason},
          },
        }),
        'm1',
        'main',
      ).waitingFor?.kind;

      expect(waiting(null), isNull);
      expect(waiting('busy'), RoutineWaitKind.busy);
      expect(waiting('active-hours'), RoutineWaitKind.offHours);
      expect(waiting('moon'), RoutineWaitKind.other);
    });

    test('one that only runs by hand is an inactive one', () {
      final routine = routineOf(
        CronJob.fromJson({
          ...job,
          'enabled': false,
          'createdAtMs': 5000,
          'schedule': {'kind': 'cron', 'expr': byHandExpression},
          'state': {'nextRunAtMs': 99999999},
        }),
        'm1',
        'main',
      );
      expect(routine.timing, isA<RunByHand>());
      expect(routine.isEnabled, isTrue);
      expect(routine.nextRunAt, isNull);
      expect(routine.countsFrom?.millisecondsSinceEpoch, 5000);

      RoutineDraft draft(RoutineTiming timing) => RoutineDraft(
        agentId: routine.agentId,
        name: routine.name,
        prompt: routine.prompt,
        timing: timing,
      );
      expect(
        patchOf(routine, draft(const RunByHand()), isNote: false),
        isEmpty,
      );
      final hourly = patchOf(
        routine,
        draft(const RunEvery(Duration(hours: 1))),
        isNote: false,
      );
      expect(hourly['enabled'], isTrue);
      expect(hourly['schedule'], containsPair('kind', 'every'));
    });

    test('one that waits for something says so', () {
      final routine = routineOf(
        CronJob.fromJson({
          ...job,
          'enabled': true,
          'description': 'When the phone starts to charge',
          'schedule': {'kind': 'cron', 'expr': byHandExpression},
        }),
        'm1',
        'main',
      );
      expect(
        (routine.timing as RunOtherwise).text,
        'When the phone starts to charge',
      );
    });

    test('editing sends only what was changed', () async {
      await rig.until(() => rig.machine.routines != null, 'abilities');
      final routines = rig.machine.routines!;
      routines.all.changes.listen((_) {});
      await loaded(() => routines.all.value.isNotEmpty);
      final routine = routines.all.value.single;
      expect(routine.timing, isA<RunByCron>());
      expect(routine.prompt, 'brief me');
      await routines.save(
        routine,
        RoutineDraft(
          agentId: routine.agentId,
          name: routine.name,
          prompt: 'brief me well',
          timing: routine.timing,
        ),
      );
      expect(rig.requests('cron.update').single['patch'], {
        'payload': {'kind': 'agentTurn', 'message': 'brief me well'},
      });
    });
  });

  test('agents and models come from the gateway', () async {
    rig.gateway.methods['models.list'] = (p, _) => {
      'models': [
        {
          'id': 'mock-1',
          'provider': 'mock',
          'name': 'Mock One',
          'contextWindow': 100000,
          'reasoning': true,
        },
      ],
    };
    await loaded(() => rig.machine.agents.all.value.isNotEmpty);
    expect(rig.machine.agents.all.value.single.name, 'Claw');
    await rig.machine.models.refresh();
    final menu = rig.machine.models.menu.value;
    expect(menu.options.single.id, 'mock/mock-1');
    expect(menu.defaultId, 'mock/mock-1');
  });

  test('a chosen model is set before the first message of a chat', () async {
    final chat = rig.machine.newChat('main');
    rig.gateway.methods['models.list'] = (p, _) => {
      'models': [
        {'id': 'big', 'provider': 'mock', 'name': 'Big'},
      ],
    };
    await rig.machine.models.refresh();
    await chat.setModel(rig.machine.models.menu.value.options.single);
    expect(chat.details.value.modelId, 'mock/big');
    chat.send(const ChatMessage(text: 'hello'));
    await loaded(() => rig.requests('chat.send').isNotEmpty);
    final methods = [
      for (final r in rig.operator.requests)
        if (r.method == 'sessions.patch' || r.method == 'chat.send') r.method,
    ];
    expect(methods, ['sessions.patch', 'chat.send']);
    expect(rig.requests('sessions.patch').single['model'], 'mock/big');
  });

  test('skills say what they lack, and when they cannot be read', () async {
    var works = true;
    rig = Rig();
    rig.gateway.methods['skills.status'] = (p, _) => !works
        ? throw const Refusal('UNAVAILABLE', 'later')
        : {
            'workspaceDir': '/w',
            'managedSkillsDir': '/m',
            'skills': [
              {
                'name': 'Videos',
                'skillKey': 'videos',
                'description': 'Cuts them',
                'disabled': false,
                'eligible': false,
                'missing': {
                  'bins': ['ffmpeg'],
                  'env': ['VIDEO_KEY'],
                  'os': ['darwin'],
                },
              },
            ],
          };
    await rig.signIn();
    final skills = rig.machine.skills!;
    final list = skills.of('main');
    final subscription = list.changes.listen((_) {});
    addTearDown(subscription.cancel);
    await skills.refresh('main');
    expect(list.value.single.missing, const [
      SkillLack(SkillLackKind.program, 'ffmpeg'),
      SkillLack(SkillLackKind.setting, 'VIDEO_KEY'),
      SkillLack(SkillLackKind.system, 'darwin'),
    ]);

    works = false;
    await expectLater(skills.refresh('main'), throwsA(isA<Trouble>()));
    expect(list.value, hasLength(1));
  });

  test('a skill that the gateway does not switch stays as it was', () async {
    rig = Rig();
    rig.gateway.methods
      ..['skills.status'] = ((p, _) => {
        'workspaceDir': '/w',
        'managedSkillsDir': '/m',
        'skills': [
          {
            'name': 'Videos',
            'skillKey': 'videos',
            'description': '',
            'disabled': false,
            'eligible': true,
          },
        ],
      })
      ..['skills.update'] = (p, _) =>
          throw const Refusal('INVALID_REQUEST', 'unknown skill');
    await rig.signIn();
    final skills = rig.machine.skills!;
    final list = skills.of('main');
    final told = <bool>[];
    final subscription = list.changes.listen(
      (skills) => told.add(skills.single.isEnabled),
    );
    addTearDown(subscription.cancel);
    await skills.refresh('main');
    await expectLater(
      skills.setEnabled('main', 'videos', enabled: false),
      throwsA(isA<Trouble>()),
    );
    expect(rig.requests('skills.update'), hasLength(1));
    expect(list.value.single.isEnabled, isTrue);
    expect(told, isNot(contains(false)));
  });

  test('refusals of a send become troubles for the outbox', () async {
    rig.gateway.methods['chat.send'] = (p, _) =>
        throw const Refusal('INVALID_REQUEST', 'message too large');
    final chat = rig.machine.openChat('main', key);
    chat.send(const ChatMessage(text: 'x'));
    await loaded(() => rig.outbox.failures.isNotEmpty);
    expect((rig.outbox.failures.single as Trouble).kind, TroubleKind.tooLarge);
  });
}
