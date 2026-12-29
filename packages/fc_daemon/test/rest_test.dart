import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// What the migration of 2.0.0 had to leave behind comes over with the first start
/// of this version.
void main() {
  test('a home is then as if this version had moved it in', () async {
    final phone = MovedPhone('moved');
    await phone.moveRest();
    final now = await phone.contents();
    final asNew = await phone.movedInByThisVersion();

    // The rest of what this version does otherwise.
    expect(asNew.settings.remove('energy'), {'mode': 'always'});
    expect(asNew.routines.remove('past'), contains('active'));
    expect(now.routines.remove('past'), contains('paused'), reason: 'over');
    expect(asNew.secrets.remove('gateway_version1_token'), isNotNull);
    // It is not sent any more, and goes with its service.
    expect(now.secrets.remove('mcp_token_basic'), isNotNull);

    expect(now.settings, asNew.settings);
    expect(now.agents, asNew.agents);
    expect(now.routines, asNew.routines);
    expect(now.models, asNew.models);
    expect(now.permissions, asNew.permissions);
    expect(now.permissions, contains('morning'));
    expect(now.secrets, asNew.secrets);

    final (told, wouldBe) = (phone.report.whole, phone.reportAsNew);
    expect(told.counts.toJson(), wouldBe.counts.toJson());
    expect(
      told.notices.map((notice) => '$notice'),
      unorderedEquals([
        for (final notice in wouldBe.notices)
          if (notice.kind != MigrationNoticeKind.gatewayStaysOpen) '$notice',
        // 2.0.0 had closed it.
        'MigrationNotice(gatewayStaysOpen, {again: true})',
        contains('job: past'),
      ]),
    );
  });

  test('everything of it works', () async {
    final phone = MovedPhone('moved');
    await phone.moveRest();
    final (:node, :channels) = await phone.start();
    final runtime = node.runtime;

    final routines = {for (final job in runtime.cron.jobs()) job.id: job};
    expect(routines['read-news']!.nextRunAt, isNotNull);
    expect(routines['default-heartbeat']!.nextRunAt, isNotNull);
    // The first Monday, whatever the time zone of this computer is.
    final monday = routines['monday']!.nextRunAt!;
    expect(
      monday.difference(DateTime.utc(2027, 1, 4, 9)).inHours,
      inInclusiveRange(-14, 14),
    );
    expect(phone.host.places.watched.single.id, 'arrived');
    expect(
      await runtime.agents.readDocument('default', AgentDocument.soul),
      contains('I am Luna.'),
    );

    final services = {for (final it in runtime.mcp.servers) it.name: it};
    // Nobody has said yet that it may run.
    expect(services['files']!.program!.command, 'npx');
    expect(services['files']!.state, isNot(McpConnectionState.ready));
    expect(services['odd']!.headers, {'x-token'});
    expect(services['basic']!.headers, {'authorization'});
    expect(services['basic']!.hasCredential, isFalse);
    expect(runtime.mail.accounts.single.address, 'ana@example.com');

    final chef = runtime.agents.all.singleWhere((it) => it.name == 'Chef');
    expect('${chef.model}', 'open-bigmodel-cn/hand-1');
    expect((chef.temperature, chef.maxTurns), (0.2, 90));

    // What was due in the morning is in the chat where version 1 sent it.
    final telegram = channels['telegram']!;
    final sent = telegram.sent.map((message) => message.target.chatId);
    await until(() => sent.isNotEmpty);
    expect(sent, ['100']);
    // Without a word to it, as in version 1.
    await telegram.receive('Hello', id: 'n1', group: '-600', isForUs: false);
    await until(() => sent.length > 1);
    expect(sent.last, '-600');
  });

  test('what the user has done with 2.0.0 counts more', () async {
    final phone = MovedPhone('lived');
    final before = phone.settings;
    final chef = phone.settingsOf('chef');
    await phone.moveRest();

    // Neither the model nor its stand-ins, neither the messengers nor the
    // services, and not the network: they have decided about all of that.
    expect(changesIn(before, phone.settings), {
      'gateway.peer_api': false,
      'memory': {'flush_min_turns': 0},
      'voice_call': {'voice': 'Kore'},
      'email_accounts': contains('ana-example-com'),
      'approvals.tools.*camera*': null,
      'approvals.tools.camera(video=true)': 'deny',
      'approvals.tools.*notification*': null,
      'approvals.tools.notify': 'deny',
      'approvals.tools.email(action=read)': 'deny',
      'approvals.tools.email(action=search)': 'deny',
      'approvals.tools.skill_manage': null,
      'approvals.tools.skill_hub(action=install)': 'deny',
    });
    expect(changesIn(chef, phone.settingsOf('chef')), {
      'temperature': 0.2,
      'max_output_tokens': 4096,
      'revision': (chef['revision']! as int) + 1,
    });
    expect(File('${phone.home}/agents/nora/agent.json').existsSync(), isFalse);
    final routines = (await phone.contents()).routines;
    expect(routines, isNot(contains('friday')), reason: 'deleted');
    expect(routines, isNot(contains('rain')), reason: 'its agent is gone');
    expect(routines['monday'], contains('Pay the rent and tell me'));
    expect(routines['monday'], contains('paused'));
    expect(routines['default-heartbeat'], contains('Look around'));
    expect(routines['default-heartbeat'], contains('paused'));
    expect(routines['read-news'], contains('active'));
    final later = phone.report.later!;
    expect(later.counts.toJson()..removeWhere((_, count) => count == 0), {
      'routines': 4,
    });

    final (:node, :channels) = await phone.start();
    // They said no to this one, and wanted to be named in the other.
    final telegram = channels['telegram']!;
    await telegram.receive('Hello', id: 'n1', group: '-600');
    await telegram.receive('Hello', id: 'n2', group: '-500', isForUs: false);
    await telegram.receive('And you?', id: 'n3', from: '100');
    await until(
      () => telegram.sent.isNotEmpty && node.runtime.sessions.active.isEmpty,
    );
    expect(telegram.sent.single.target.chatId, isNot(startsWith('-')));
  });

  test('it happens once', () async {
    final phone = MovedPhone('moved');
    expect(isRestMissing(phone.home), isTrue);
    await phone.moveRest();
    expect(isRestMissing(phone.home), isFalse);

    final (:node, channels: _) = await phone.start();
    await node.runtime.cron.delete('read-news');
    await node.runtime.mcp.remove('files');
    await node.close();
    final left = await phone.contents();
    await phone.moveRest();
    expect((await phone.contents()).all, left.all);
    expect(left.routines, isNot(contains('read-news')));
    expect(left.settings.object('mcp_servers'), isNot(contains('files')));
  });

  test('it can die at any operation and is done once afterwards', () async {
    final reference = MovedPhone('moved');
    final counter = DyingDisk(reference.folder.path, 1 << 30);
    await IOOverrides.runWithIOOverrides(reference.moveRest, counter);
    final done = await reference.contents();
    expect(counter.operations, greaterThan(40));

    for (var limit = 0; limit < counter.operations; limit++) {
      final phone = MovedPhone('moved');
      await expectLater(
        IOOverrides.runWithIOOverrides(
          phone.moveRest,
          DyingDisk(phone.folder.path, limit),
        ),
        throwsA(isA<MigrationPostponed>()),
        reason: 'operation $limit',
      );
      await phone.moveRest();
      expect((await phone.contents()).all, done.all, reason: 'at $limit');
      expect(phone.report.toJson(), reference.report.toJson());
    }
  });

  /// Lets the app die at each operation of the try after [tries] others, and
  /// start again after [meanwhile]. Returns for each whether everything came.
  Future<List<bool>> endsOf({
    int tries = 0,
    void Function(MovedPhone phone)? meanwhile,
  }) async {
    MovedPhone make() => MovedPhone('moved')..hasTried(tries);
    final reference = make();
    final before = await reference.contents();
    final counter = DyingDisk(reference.folder.path, 1 << 30);
    await IOOverrides.runWithIOOverrides(reference.moveRest, counter);
    final done = await reference.contents();

    final ends = <bool>[];
    for (var limit = 0; limit < counter.operations; limit++) {
      final phone = make();
      await expectLater(
        IOOverrides.runWithIOOverrides(
          phone.moveRest,
          DyingDisk(phone.folder.path, limit),
        ),
        throwsA(isA<MigrationPostponed>()),
      );
      meanwhile?.call(phone);
      await phone.moveRest();
      expect(isRestMissing(phone.home), isFalse);
      final isDone = phone.report.later != null;
      ends.add(isDone);
      // What is in the keychain already stays there.
      expect(
        (await phone.contents()).all.take(4),
        (isDone ? done : before).all.take(4),
        reason: 'at $limit',
      );
    }
    return ends;
  }

  test('if the old data goes meanwhile, it is all or nothing', () async {
    final ends = await endsOf(
      meanwhile: (phone) => phone.old.deleteSync(recursive: true),
    );
    expect(ends, contains(true));
    expect(ends.skipWhile((isDone) => !isDone), everyElement(isTrue));
  });

  test('what the last try has begun is finished', () async {
    expect(await endsOf(tries: 2), containsAll([true, false]));
  });

  test('a keychain that is locked postpones it, however often', () async {
    final phone = MovedPhone('moved');
    final before = await phone.contents();
    var uses = 0;
    // Each time it is open for a little longer.
    for (; isRestMissing(phone.home); uses++) {
      try {
        await phone.moveRest(secrets: OpenForAWhile(phone.host.secrets, uses));
      } on MigrationPostponed catch (postponed) {
        expect(postponed.reason, MigrationObstacle.keychainUnavailable);
        expect((await phone.contents()).all.take(4), before.all.take(4));
      }
    }
    expect(uses, greaterThan(8));
    expect(phone.report.later!.counts.routines, 7);
  });

  test('what ended the app three times is not tried again', () async {
    final phone = MovedPhone('moved')..hasTried(3);
    final before = await phone.contents();
    await phone.moveRest();
    expect(isRestMissing(phone.home), isFalse);
    expect(phone.report.later, isNull);
    expect((await phone.contents()).all, before.all);
  });

  test('nobody else has a rest', () async {
    final phone = MovedPhone('moved');
    await phone.movedInByThisVersion();
    expect(isRestMissing('${phone.folder.path}/new'), isFalse);
    File('${phone.home}/migration.json').deleteSync();
    expect(isRestMissing(phone.home), isFalse, reason: 'restored or new');
  });

  test('without the old data nothing changes', () async {
    final phone = MovedPhone('moved');
    final before = await phone.contents();
    phone.old.deleteSync(recursive: true);
    await phone.moveRest();
    expect((await phone.contents()).all, before.all);
    expect(isRestMissing(phone.home), isFalse);
    expect(phone.report.later, isNull);
    expect(phone.report.counts.routines, 5);
  });
}
