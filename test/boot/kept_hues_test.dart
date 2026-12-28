import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/agent_look.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/core/kept_hues.dart';

import '../local/support.dart' show obedientModel;
import '../support/app_harness.dart';
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('after a start an agent has its color before it is there', () async {
    final phone = AppPhone(llm: obedientModel);
    await phone.open();
    final agents = phone.core.phone.agents;
    final [agent] = await until(agents.all, (all) => all.isNotEmpty);
    AgentHue shown() =>
        phone.core.faces.of(phoneMachineId, agent.id, name: '').hue;
    final other = AgentHue.values.firstWhere(
      (hue) => hue != AgentHue.forSeed('$phoneMachineId/${agent.id}'),
    );
    await agents.save(agent.copyWith(hue: other.index));
    await until(agents.all, (all) => all.single.hue == other.index);
    expect(shown(), other);
    await phone.core.preferences.flush();
    await phone.endProcess();

    await phone.open(waitsForAgents: false);
    expect(phone.core.phone.agents.all.value, isEmpty);
    expect(shown(), other);
  });

  test('what a deleted agent had is forgotten', () async {
    final preferences = Preferences.inMemory();
    final agents = FakeThisPhone(
      agents: [
        agentNamed('Molty', hue: AgentHue.coral.index),
        agentNamed('Ada', id: 'ada', hue: AgentHue.sky.index),
      ],
    ).agents;
    final hues = KeptHues(agents, preferences)..start();
    String? kept(String id) =>
        preferences.text(hueSetting(phoneMachineId, id)).value;
    expect(kept('ada'), 'sky');
    // While the agents start again nothing is known.
    agents.all.value = const [];
    await pumpEventQueue();
    expect(kept('ada'), 'sky');
    hues.forget('ada');
    expect(kept('ada'), isNull);
    await hues.close();
  });

  testWidgets('a page shows the last color until the agents are there', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    final agents = app.thisPhone.agents.all;
    final known = agents.value;
    app.preferences.text(hueSetting(phoneMachineId, known.first.id)).value =
        'tangerine';
    agents.value = const [];
    await app.pump(tester);
    final orbs = tester.widgetList<AgentOrb>(find.byType(AgentOrb));
    expect(orbs.map((orb) => orb.hue), contains(AgentHue.tangerine));
  });
}
