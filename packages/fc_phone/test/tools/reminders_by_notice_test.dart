import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

/// Monday, January 4, 2027, 10:00 on the wall.
void main() {
  Map<String, Object?> reminderOf(Map<String, Object?> data) =>
      data['reminder']! as Map<String, Object?>;

  test('"Remind me at 9 to call Ana" is kept by the phone', () async {
    final h = Harness();
    final result = await h.tools.run(
      HostToolCall(
        name: 'notify',
        arguments: const {
          'title': 'Call Ana',
          'message': 'About the keys.',
          'at': '2027-01-05T09:00',
        },
        context: ToolContext(
          agentId: 'main',
          sessionId: 's1',
          principal: Principal.owner,
          workspace: h.workspace.path,
          cancel: CancelToken(),
        ),
      ),
    );

    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('2027-01-05T09:00:00+01:00'));
    final kept = h.phone.plannedNotices.kept.single;
    expect((kept.title, kept.body), ('Call Ana', 'About the keys.'));
    expect(kept.next, h.at(1, 5, 9));
    expect(kept.askedBy, 'Ada');
    // A tap opens the conversation of the turn.
    expect(kept.about, (agentId: 'main', sessionId: 's1'));
    expect(h.phone.doors.notices, isEmpty);
    expect(h.phone.called, ['plannedNotices.add']);
  });

  test('a time alone is the next one, and with days it repeats', () async {
    final h = Harness();
    final later = await h.ok('notify', {'title': 'Tea', 'time': '16:30'});
    final tomorrow = await h.ok('notify', {'title': 'Tea', 'time': '9:00'});
    expect(reminderOf(later)['comes_at'], '2027-01-04T16:30:00+01:00');
    expect(reminderOf(tomorrow)['comes_at'], '2027-01-05T09:00:00+01:00');
    expect(h.phone.plannedNotices.plans.map((it) => it.time), [null, null]);

    final weekly = await h.ok('notify', {
      'action': 'show',
      'title': 'Bins',
      'time': '20:00',
      'weekdays': ['sun', 'Tuesday'],
    });
    expect(reminderOf(weekly)['time'], '20:00');
    expect(reminderOf(weekly)['weekdays'], ['tue', 'sun']);
    expect(h.phone.plannedNotices.plans.last.weekdays, {2, 7});
  });

  test('"in a minute" needs no arithmetic', () async {
    final h = Harness();
    for (final minutes in <Object>[1, '1', 1.0]) {
      final data = await h.ok('notify', {
        'title': 'sacar la ropa',
        'in_minutes': minutes,
      });
      expect(reminderOf(data)['comes_at'], '2027-01-04T10:01:00+01:00');
    }
    // Only one of the two texts is enough.
    final data = await h.ok('notify', {'message': 'Tea', 'in_minutes': 90});
    expect(reminderOf(data)['title'], 'Tea');
    expect(reminderOf(data)['message'], isNull);
    expect(reminderOf(data)['comes_at'], '2027-01-04T11:30:00+01:00');
    // Whoever has miscounted learns what time it is.
    expect(
      await h.refused('notify', {'title': 'x', 'at': '2027-01-04T09:59'}),
      contains('it is 2027-01-04T10:00:00+01:00 now'),
    );
  });

  test('from a messenger it says where it comes, and needs no phone', () async {
    final h = Harness();
    HostToolCall call(Map<String, Object?> arguments, {String? messenger}) =>
        HostToolCall(
          name: 'notify',
          arguments: arguments,
          messenger: messenger,
          context: ToolContext(
            agentId: 'main',
            principal: Principal.owner,
            workspace: h.workspace.path,
            cancel: CancelToken(),
          ),
        );
    const weekly = {
      'title': 'Bins',
      'time': '9:00',
      'weekdays': ['mon', 'tue'],
      'silent': true,
    };
    final card = await h.tools.describe(call(weekly, messenger: 'Telegram'));
    expect(card.explanation, contains('your chat on Telegram'));

    h.phone.setPermission(PhoneAbility.notices, PermissionState.denied);
    final result = await h.tools.run(call(weekly, messenger: 'Telegram'));
    expect(result.isError, isFalse);
    expect(result.data['not_on_phone'], isNotEmpty);
    expect(result.data['reminder'], {
      'title': 'Bins',
      // Nine is over today.
      'comes_at': '2027-01-05T09:00:00+01:00',
      'time': '09:00',
      'weekdays': ['mon', 'tue'],
      'silent': true,
    });
    expect((await h.tools.run(call(weekly))).isError, isTrue);
  });

  test('what cannot come is refused before anybody is asked', () async {
    final h = Harness();
    for (final arguments in <Map<String, Object?>>[
      {'at': '2027-01-05T09:00'},
      {'title': 'x', 'at': '2027-01-04T09:59'},
      {'title': 'x', 'at': '2027-01-05'},
      {'title': 'x', 'at': '2029-01-05T09:00'},
      {'title': 'x', 'at': '2027-01-05T09:00', 'time': '09:00'},
      {'title': 'x', 'time': '24:30'},
      {'title': 'x', 'in_minutes': 0},
      {'title': 'x', 'in_minutes': 5, 'time': '09:00'},
      {'title': 'x', 'in_minutes': 5, 'at': '2027-01-05T09:00'},
      {
        'title': 'x',
        'weekdays': ['mon'],
      },
      {'action': 'cancel', 'title': 'x'},
      {'action': 'ring', 'title': 'x'},
    ]) {
      await h.refused('notify', arguments);
    }
    expect(h.phone.called, isEmpty);
  });

  test('one is listed and cancelled by its id and its title', () async {
    final h = Harness();
    await h.ok('notify', {'title': 'Second', 'at': '2027-02-01T09:00'});
    await h.ok('notify', {'title': 'First', 'at': '2027-01-20T09:00'});

    final all = objects(
      (await h.ok('notify', {'action': 'list'}))['reminders'],
    );
    expect(all.map((it) => it['title']), ['First', 'Second']);
    expect(all.first['agent'], 'Ada');

    final id = all.first['id'];
    expect(
      await h.refused('notify', {
        'action': 'cancel',
        'id': id,
        'title': 'Second',
      }),
      contains('"First"'),
    );
    await h.call('notify', {'action': 'cancel', 'id': id, 'title': 'first'});
    expect(h.phone.plannedNotices.kept.single.title, 'Second');
    expect(
      await h.refused('notify', {
        'action': 'cancel',
        'id': id,
        'title': 'First',
      }),
      contains('no reminder'),
    );
  });

  test('says when the phone may be late', () async {
    final h = Harness();
    h.phone.plannedNotices.isExact = false;
    final data = await h.ok('notify', {'title': 'Tea', 'time': '16:30'});
    expect(data['note'], contains('minutes late'));
  });

  test('the owner sets one from a messenger without a question', () {
    final tool = Harness().tool('notify')!;
    expect(tool.isOwnerOnly, isTrue);
    expect(tool.descriptor.risk, ToolRisk.write);
    expect(tool.actionRisks['cancel'], ToolRisk.write);
    // Agents of other machines may have written what is in the list.
    expect(tool.actions['list']!.hasUntrustedOutput, isTrue);
    expect(tool.descriptor.hasUntrustedOutput, isFalse);
  });

  test('a card says what comes and when', () async {
    final h = Harness();
    final once = await h.card('notify', {
      'title': 'Call Ana',
      'at': '2027-01-05T09:00',
    });
    expect(once.action, contains('Remind you of something'));
    expect(once.action, contains('Tue 5 Jan 2027, 09:00'));
    expect(once.action, contains('Title: Call Ana'));
    final weekly = await h.card('notify', {
      'title': 'Bins',
      'time': '20:00',
      'weekdays': ['tue'],
    });
    expect(weekly.action, contains('20:00 on Tue'));

    await h.ok('notify', {'title': 'Tea', 'time': '16:30'});
    final id = h.phone.plannedNotices.kept.single.id;
    final cancel = await h.card('notify', {
      'action': 'cancel',
      'id': id,
      'title': 'Something else',
    });
    expect(cancel.action, contains('Cancel a reminder: “Tea”'));
    expect(cancel.facts.canBeUndone, isFalse);
  });

  test('tools that a reminder could be mistaken for lead here', () {
    for (final h in [Harness(), Harness(isAndroid: false)]) {
      for (final name in ['alarm', 'calendar', 'reminders']) {
        final tool = h.tool(name);
        if (tool == null) continue;
        expect(
          tool.descriptor.description,
          contains('use notify with a time'),
          reason: name,
        );
      }
      expect(h.tool('notify')!.descriptor.isEager, isTrue);
    }
  });
}
