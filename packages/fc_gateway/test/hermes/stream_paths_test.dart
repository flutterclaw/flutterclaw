import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/rest/views/workspace_paths.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';
import '../support/pieces.dart';

void main() {
  test('a path split over pieces never reaches a client, and the offsets '
      'count what was sent', () async {
    final lab = await Lab.open();
    final client = await lab.connect();
    final id = await client.create();
    final workspace = lab.phone.runtime.agents.defaultAgent.workspace;
    const root = VirtualWorkspace.root;
    lab.model.answers(
      inPieces(
        'Saved at $workspace/a.txt, as you asked. See $workspace',
        reasoning: 'It goes to $workspace',
      ),
    );

    final receipt = await client.submit(id, 'save', id: 'p1');
    await client.endOf(receipt);

    final text = StringBuffer();
    final thought = StringBuffer();
    for (final event in client.events) {
      final piece = event.payload.str('text') ?? '';
      if (event.type == 'message.delta') {
        expect(event.payload.integer('offset'), text.length);
        text.write(piece);
      }
      if (event.type == 'reasoning.delta') thought.write(piece);
    }
    expect('$text', 'Saved at $root/a.txt, as you asked. See $root');
    expect('$thought', 'It goes to $root');
  });
}
