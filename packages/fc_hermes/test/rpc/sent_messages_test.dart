import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_gateway.dart';
import '../support/rig.dart';

const _file = HermesAttachment(path: '/tmp/a.png', mimeType: 'image/png');

ApprovalPrompt _approval() =>
    ApprovalPrompt.fromJson(const {'prompt_id': 'p1'}, sessionId: 'a');

/// Every request this package can send about a session or the server.
Map<String, Future<Object?> Function(HermesGateway gateway)> _requests() => {
  'create': (g) => g.sessions.create(
    requestId: 'r',
    profile: 'default',
    title: 'T',
    model: 'm',
    provider: 'p',
    reasoning: 'high',
    workspace: '/tmp',
  ),
  'listStored': (g) =>
      g.sessions.listStored(profile: 'default', includeHidden: true),
  'listLive': (g) => g.sessions.listLive(profile: 'default'),
  'transcript': (g) => g.sessions.transcript('a'),
  'usage': (g) => g.sessions.usage('a'),
  'contextBreakdown': (g) => g.sessions.contextBreakdown('a'),
  'interrupt': (g) => g.sessions.interrupt('a'),
  'processes': (g) => g.sessions.processes('a'),
  'killProcess': (g) => g.sessions.killProcess('a', 'p1'),
  'interruptSubagent': (g) => g.sessions.interruptSubagent('a', 's1'),
  'rename': (g) => g.sessions.changes.rename('a', 'New'),
  'archive': (g) => g.sessions.changes.archive('a'),
  'setModel': (g) => g.sessions.changes.setModel('a', model: 'm'),
  'setReasoning': (g) => g.sessions.changes.setReasoning('a', 'low'),
  'setWorkspace': (g) => g.sessions.changes.setWorkspace('a', '/tmp'),
  'branch': (g) => g.sessions.changes.branch('a', title: 'B'),
  'compress': (g) => g.sessions.changes.compress('a', focus: 'x'),
  'submit': (g) => g.prompts.submit('a', 'hi', submissionId: 's1'),
  'steer': (g) => g.prompts.steer('a', 'more'),
  'redirect': (g) => g.prompts.redirect('a', 'other'),
  'answerApproval': (g) =>
      g.prompts.answerApproval(_approval(), ApprovalChoice.session),
  'profiles': (g) => g.catalog.profiles(),
  'models': (g) => g.catalog.models(sessionId: 'a', refresh: true),
  'commands': (g) => g.catalog.commands(profile: 'default'),
  'runCommand': (g) => g.catalog.runCommand('a', '/help'),
  'completeCommand': (g) => g.catalog.completeCommand('/he', sessionId: 'a'),
  'completePath': (g) => g.catalog.completePath('sr', workspace: '/tmp'),
  'toolsets': (g) => g.catalog.toolsets(sessionId: 'a'),
  'setToolsets': (g) => g.catalog.setToolsets(['web'], isEnabled: false),
  'skillNames': (g) => g.catalog.skillNames(profile: 'default'),
  'mcpServers': (g) => g.catalog.mcpServers(),
  'getConfig': (g) => g.catalog.getConfig('model', sessionId: 'a'),
  'setConfig': (g) => g.catalog.setConfig('reasoning', 'low', sessionId: 'a'),
  'usageBars': (g) => g.catalog.usageBars(),
  'isProviderConfigured': (g) => g.catalog.isProviderConfigured(),
  'jobs': (g) => g.automations.jobs(profile: 'default'),
};

/// Requests that older servers do not have.
Map<String, Future<Object?> Function(HermesGateway gateway)> _canonicalOnly() =>
    {
      'listStored by text': (g) =>
          g.sessions.listStored(query: 'x', cursor: 'c'),
      'export': (g) => g.sessions.export('a', redact: true),
      'interrupt and hold': (g) => g.sessions.interrupt('a', holdQueue: true),
      'setFlags': (g) => g.sessions.changes.setFlags('a', pinned: true),
      'rewind': (g) => g.sessions.changes.rewind('a', rowId: 3),
      'reset': (g) => g.sessions.changes.reset('a'),
      'submit with everything': (g) => g.prompts.submit(
        'a',
        'hi',
        submissionId: 's1',
        attachments: const [_file],
        queued: true,
      ),
      'receipt': (g) => g.prompts.receipt('a', 'x1', includeResult: true),
      'cancelQueued': (g) => g.prompts.cancelQueued('a', 'x1'),
      'replaceQueued': (g) =>
          g.prompts.replaceQueued('a', 'x1', 'new', submissionId: 's2'),
      'steerQueued': (g) => g.prompts.steerQueued('a', 'x1'),
      'sendQueuedNext': (g) => g.prompts.sendQueuedNext('a', 'x1'),
      'resumeQueue': (g) => g.prompts.resumeQueue('a'),
      'resolveUnknown': (g) => g.prompts.resolveUnknown(
        'a',
        const HermesAdmission(id: 'x1', status: AdmissionStatus.unknown),
      ),
      'steer with a file': (g) =>
          g.prompts.steer('a', 'look', attachments: const [_file]),
      'answerClarify': (g) => g.prompts.answerClarify(
        ClarifyPrompt.fromJson(const {
          'prompt_id': 'p',
          'question': '?',
        }, sessionId: 'a'),
        const {'q0': 'yes'},
      ),
      'inbox': (g) => g.automations.inbox(limit: 5),
      'markRead': (g) => g.automations.markRead('a'),
      'runNow': (g) => g.automations.runNow('j1', requestId: 'r'),
      'delete': (g) => g.sessions.changes.delete('a'),
    };

const _admission = {
  'admission_id': 'x1',
  'status': 'started',
  'ref': {'session_id': 'a', 'profile_id': 'default'},
};

Future<void> _expectAccepted(
  FakeGateway server,
  Map<String, Future<Object?> Function(HermesGateway gateway)> requests,
) => Rig.run(server: server, (rig) async {
  server.addSession('a').liveId = server.isCanonical ? 'a' : 'live-a';
  if (!server.isCanonical) {
    server.sessions['live-a'] = server.sessions['a']!;
  }
  await rig.open('a');
  for (final MapEntry(key: name, value: send) in requests.entries) {
    server.received.clear();
    Object? refusal;
    // Answers are checked elsewhere; here it counts what the server gets.
    final done = send(rig.gateway)
        .then<void>((_) {}, onError: (Object error) => refusal = error);
    await rig.time.settle();
    await done;
    expect(server.received, isNotEmpty, reason: '$name sent nothing');
    if (refusal case final RpcError error) fail('$name: $error');
    if (refusal case final HermesUnsupported error) fail('$name: $error');
  }
});

void main() {
  FakeGateway server({required bool isCanonical}) {
    final server = FakeGateway(isCanonical: isCanonical);
    for (final method in [
      'prompt.receipt',
      'prompt.replace_queued',
      'prompt.steer_queued',
      'prompt.send_queued_next',
      'prompt.resolve_unknown',
      'prompt.cancel',
    ]) {
      server.handlers[method] = (_) => _admission;
    }
    server.handlers['cron.manage'] = (_) => {
      'success': true,
      'jobs': <Object>[],
    };
    return server;
  }

  test(
    'current servers accept everything we send',
    () => _expectAccepted(server(isCanonical: true), {
      ..._requests(),
      ..._canonicalOnly(),
    }),
  );

  test(
    'older servers accept everything we send',
    () => _expectAccepted(server(isCanonical: false), {
      ..._requests(),
      'delete': (g) => g.sessions.changes.delete('a'),
    }),
  );

  test('uploads have the published shape', () async {
    final gateway = server(isCanonical: true);
    for (final method in [
      'image.attach_bytes',
      'media.attach_bytes',
      'file.attach',
    ]) {
      gateway.handlers[method] = (_) => {
        'attached': true,
        'path': '/data/x',
        'ref_text': '[x]',
      };
    }
    await Rig.run(server: gateway, (rig) async {
      gateway.addSession('a');
      await rig.open('a');
      final prompts = rig.gateway.prompts;
      final bytes = Uint8List.fromList([1, 2, 3]);
      final image = await prompts.attachImage('a', bytes, filename: 'a.png');
      expect(image.path, '/data/x');
      expect(
        gateway.paramsOf('image.attach_bytes').single['content_base64'],
        'AQID',
      );
      await prompts.attachMedia(
        'a',
        bytes,
        filename: 'a.m4a',
        mimeType: 'audio/mp4',
      );
      final file = await prompts.attachFile(
        'a',
        bytes,
        filename: 'a.pdf',
        mimeType: 'application/pdf',
      );
      expect(file.referenceText, '[x]');
      expect(
        gateway.paramsOf('file.attach').single['data_url'],
        'data:application/pdf;base64,AQID',
      );
    });
  });

  test('a file the server did not take is an error', () async {
    final gateway = server(isCanonical: true);
    gateway.handlers['image.attach_bytes'] = (_) => {
      'attached': false,
      'message': 'Too large',
    };
    await Rig.run(server: gateway, (rig) async {
      gateway.addSession('a');
      await rig.open('a');
      await expectLater(
        rig.gateway.prompts.attachImage('a', Uint8List(1), filename: 'a.png'),
        throwsA(isA<RpcError>()),
      );
    });
  });

  group('prompts', () {
    test('a prompt has no empty list of attachments', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a');
        rig.server.handlers['prompt.submit'] = (_) => {
          ..._admission,
          'status': 'queued',
        };
        await rig.open('a');
        final result = await rig.gateway.prompts.submit(
          'a',
          'hi',
          submissionId: 's1',
        );
        expect(result.disposition, SubmitDisposition.queued);
        expect(result.admission!.id, 'x1');
        final sent = rig.server.paramsOf('prompt.submit').single;
        expect(sent, isNot(contains('attachments')));
        expect(sent['submission_id'], 's1');
        expect(sent['clarify_batch'], isTrue);
      });
    });

    test('an older server gets no field it does not know', () async {
      final gateway = server(isCanonical: false);
      gateway.handlers['prompt.submit'] = (_) => {'status': 'streaming'};
      await Rig.run(server: gateway, (rig) async {
        gateway.addSession('a').liveId = 'live-a';
        gateway.sessions['live-a'] = gateway.sessions['a']!;
        await rig.open('a');
        final result = await rig.gateway.prompts.submit(
          'a',
          'hi',
          submissionId: 's1',
        );
        expect(result.disposition, SubmitDisposition.started);
        expect(gateway.paramsOf('prompt.submit').single, {
          'session_id': 'live-a',
          'text': 'hi',
        });
        gateway.publish(gateway.sessions['a']!, 'notice', {'message': 'x'});
        await rig.time.settle();
        expect(rig.story('a'), ['snapshot 0', 1]);
      });
    });

    test('a correction that comes too late is not an error', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a');
        rig.server.handlers['session.steer'] = (_) => throw const RpcError(
          4009,
          'no turn',
          data: {'reason': 'execution_not_ready'},
        );
        await rig.open('a');
        final result = await rig.gateway.prompts.steer('a', 'more');
        expect(result.delivered, isFalse);
        expect(result.reason, 'execution_not_ready');
      });
    });

    test('taking back a prompt that has started says so', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a');
        rig.server.handlers['prompt.cancel'] = (_) => throw const RpcError(
          4009,
          'too late',
          data: {'reason': 'admission_started'},
        );
        await rig.open('a');
        expect(await rig.gateway.prompts.cancelQueued('a', 'x1'), isFalse);
      });
    });
  });

  test('stopping an idle session stops nothing', () async {
    await Rig.run((rig) async {
      rig.server.addSession('a');
      rig.server.handlers['session.interrupt'] = (_) => {
        'status': 'interrupted',
        'execution_state': 'idle',
      };
      await rig.open('a');
      expect(await rig.gateway.sessions.interrupt('a'), isFalse);
    });
  });

  group('changes', () {
    const conflict = RpcError(
      4090,
      'conflict',
      data: {
        'reason': 'revision_conflict',
        'revision': 7,
        'execution_generation': 2,
      },
    );

    test('are based on the last revision and repeated once', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a').revision = 5;
        var isFirst = true;
        rig.server.handlers['session.mutate'] = (params) {
          if (isFirst) {
            isFirst = false;
            throw conflict;
          }
          return {'session_id': 'a', 'operation': 'rename', 'revision': 8};
        };
        await rig.open('a');
        final changes = rig.gateway.sessions.changes;
        await changes.rename('a', 'New');
        await changes.archive('a');
        final sent = rig.server.paramsOf('session.mutate');
        expect(sent.map((p) => p['expected_revision']), [5, 7, 8]);
        expect(sent[0]['request_id'], sent[1]['request_id']);
        expect(sent[2]['request_id'], isNot(sent[1]['request_id']));
      });
    });

    test('are repeated when a turn began in the meantime', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a');
        var isFirst = true;
        rig.server.handlers['session.mutate'] = (params) {
          if (isFirst) {
            isFirst = false;
            throw const RpcError(
              4090,
              'conflict',
              data: {
                'reason': 'stale_generation',
                'revision': 0,
                'execution_generation': 1,
              },
            );
          }
          return {'session_id': 'a', 'operation': 'rename', 'revision': 1};
        };
        await rig.open('a');
        await rig.gateway.sessions.changes.rename('a', 'New');
        expect(
          rig.server
              .paramsOf('session.mutate')
              .map((p) => p['expected_generation']),
          [0, 1],
        );
      });
    });

    test('never branch from a transcript that was rewritten', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a');
        rig.server.handlers['session.mutate'] = (_) => throw conflict;
        await rig.open('a');
        await expectLater(
          rig.gateway.sessions.changes.branch('a', throughRowId: 3),
          throwsA(isA<RpcError>()),
        );
        expect(rig.server.paramsOf('session.mutate'), hasLength(1));
      });
    });

    test('that destroy something are not repeated blindly', () async {
      await Rig.run((rig) async {
        rig.server.addSession('a');
        rig.server.handlers['session.mutate'] = (_) => throw conflict;
        await rig.open('a');
        await expectLater(
          rig.gateway.sessions.changes.delete('a'),
          throwsA(isA<RpcError>()),
        );
        expect(rig.server.paramsOf('session.mutate'), hasLength(1));
      });
    });

    test('of closed sessions follow them for the request only', () async {
      await Rig.run((rig) async {
        final session = rig.server.addSession('a')..revision = 3;
        await rig.gateway.sessions.changes.rename('a', 'New');
        await rig.time.settle();
        expect(rig.server.methods.skip(2), [
          'session.resume',
          'session.mutate',
          'session.detach',
        ]);
        expect(session.isFollowed, isFalse);
      });
    });

    test('an older server cannot do all of them', () async {
      await Rig.run(server: server(isCanonical: false), (rig) async {
        final sessions = rig.gateway.sessions;
        // Doing something else instead would be worse than a refusal.
        for (final send in <Future<Object?> Function()>[
          () => sessions.changes.reset('a'),
          () => sessions.changes.branch('a', throughRowId: 3),
          () => sessions.listStored(query: 'x'),
        ]) {
          await expectLater(send(), throwsA(isA<HermesUnsupported>()));
        }
      });
    });
  });
}
