import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/core/deleted_agents.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/fake_this_phone.dart';

void main() {
  final notes = Preferences.inMemory();
  late FakeThisPhone phone;
  final forgotten = <String>[];
  final homes = <String>[];
  Exception? trouble;

  DeletedAgents start(List<AgentProfile> agents) {
    phone = FakeThisPhone(agents: agents);
    return DeletedAgents(
      phone,
      notes: notes.text(DeletedAgents.setting),
      forget: {
        'linux': (agent) async => homes.add(agent),
        'sign-ins': (agent) async {
          forgotten.add(agent);
          if (trouble case final trouble?) throw trouble;
        },
      },
    )..start();
  }

  setUp(() {
    notes.text(DeletedAgents.setting).value = null;
    forgotten.clear();
    homes.clear();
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

  test('what worked is not repeated, for it may belong to a new one', () async {
    final deleted = start([molty, ada]);
    trouble = Exception('The browser does not answer');
    phone.agents.all.value = [molty];
    await pumpEventQueue();
    phone.agents.all.value = [molty, ada];
    await pumpEventQueue();
    await deleted.close();
    await start([molty, ada]).close();
    await pumpEventQueue();
    expect(forgotten, hasLength(3));
    expect(homes, [ada.id]);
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
      '{"known":[1],"owed":[2]}',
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
