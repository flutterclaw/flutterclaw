import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/core/deleted_agents.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/fake_this_phone.dart';

void main() {
  final notes = Preferences.inMemory();
  late FakeThisPhone phone;
  final forgotten = <String>[];
  Exception? trouble;

  DeletedAgents start(List<AgentProfile> agents) {
    phone = FakeThisPhone(agents: agents);
    return DeletedAgents(
      phone,
      notes: notes.text(DeletedAgents.setting),
      forget: (agent) async {
        forgotten.add(agent.id);
        if (trouble case final trouble?) throw trouble;
      },
    )..start();
  }

  setUp(() {
    notes.text(DeletedAgents.setting).value = null;
    forgotten.clear();
    trouble = null;
  });

  final molty = agentNamed('Molty');
  final ada = agentNamed('Ada', id: 'ada');

  test('what a deleted agent leaves is forgotten once', () async {
    final deleted = start([molty, ada]);
    // While the agents start again nothing is known.
    phone.agents.all
      ..value = const []
      ..value = [molty, ada];
    await pumpEventQueue();
    expect(forgotten, isEmpty);
    phone.agents.all.value = [molty];
    await pumpEventQueue();
    phone.agents.all.value = [molty, agentNamed('Ben', id: 'ben')];
    await pumpEventQueue();
    expect(forgotten, [ada.id]);
    await deleted.close();
  });

  test('what failed is tried again after the next start', () async {
    final deleted = start([molty, ada]);
    trouble = Exception('The browser does not answer');
    phone.agents.all.value = [molty];
    await pumpEventQueue();
    await deleted.close();
    expect(forgotten, [ada.id]);

    trouble = null;
    // Also when another agent has the same name by now.
    await start([molty, ada]).close();
    await pumpEventQueue();
    expect(forgotten, [ada.id, ada.id]);
    await start([molty, ada]).close();
    await pumpEventQueue();
    expect(forgotten, hasLength(2));
  });

  test('an agent deleted just before the end is noticed', () async {
    await start([molty, ada]).close();
    await start([molty]).close();
    await pumpEventQueue();
    expect(forgotten, [ada.id]);
  });

  test('damaged notes are no notes', () async {
    for (final damaged in [
      '{',
      '[]',
      '{"known": 1}',
      '{"known":{"a":1},"owed":{}}',
    ]) {
      notes.text(DeletedAgents.setting).value = damaged;
      await start([molty]).close();
    }
    await pumpEventQueue();
    expect(forgotten, isEmpty);
  });

  test('all of them are forgotten together, and what failed again', () async {
    final deleted = start([molty, ada]);
    trouble = Exception('The browser does not answer');
    await deleted.forgetAll();
    expect(forgotten, unorderedEquals([molty.id, ada.id]));
    forgotten.clear();
    trouble = null;
    phone.agents.all.value = [agentNamed('Nova', id: 'nova')];
    await pumpEventQueue();
    expect(forgotten, unorderedEquals([molty.id, ada.id]));
    await deleted.close();
  });
}
