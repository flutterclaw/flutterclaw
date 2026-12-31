import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakePhoneModel;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// An agent on the model that is built into the phone: only that model is a
/// fake, and the phone around it. The runtime, its tools and the client for
/// models are the real ones.
void main() {
  late Directory home;
  late FakePhone phone;
  late FakeHost host;
  late FakePhoneModel model;
  late LocalNode node;

  setUp(() async {
    home = Directory.systemTemp.createTempSync('fc_built_in_');
    addTearDown(() => home.deleteSync(recursive: true));
    phone = FakePhone(isAndroid: true);
    final tools = PhoneTools(phone, tools: deviceTools());
    model = FakePhoneModel();
    host = FakeHost(
      tools: tools.tools,
      status: const DeviceStatus(
        platform: 'android',
        timeZone: 'Europe/Berlin',
        // Nothing here needs a network.
        isOnline: false,
      ),
    )..phoneModel = model;
    host.tools
      ..handler = tools.run
      ..describer = tools.describe;
    node = await LocalNode.start(
      NodeOptions(home: '${home.path}/data', version: '2.0.0'),
      host: host,
      configure: {
        'gateway': {'enabled': false},
      },
    );
    addTearDown(node.close);
    addTearDown(() async {
      await tools.close();
      phone.dispose();
    });
  });

  Future<TurnCompleted> ask(String text) async {
    final runtime = node.runtime;
    final session = await runtime.sessions.create(
      const NewSession(requestId: 'r1'),
      by: Principal.owner,
    );
    final end = runtime.events
        .where((event) => event is TurnCompleted)
        .cast<TurnCompleted>()
        .firstWhere((event) => event.sessionId == session.id);
    await runtime.prompts.submit(
      PromptSubmission(sessionId: session.id, submissionId: 's1', text: text),
      by: Principal.owner,
    );
    return end;
  }

  test('is connected without a key, and answers with tools', () async {
    final view = await node.runtime.models.connect(phoneProviderId);
    expect(view.isConfigured, isTrue);
    expect(view.isLocal, isTrue);
    expect(view.name, 'Gemini Nano');
    expect(node.runtime.models.defaultModel, model.state!.ref);

    model.answers = const [
      [
        PhoneModelEnd(
          calls: [
            PhoneModelCall(
              id: '',
              name: 'notify',
              argumentsJson: '{"title":"Tea","in_minutes":5}',
            ),
          ],
        ),
      ],
      [PhoneModelText('I will remind you.'), PhoneModelEnd()],
    ];
    final end = await ask('Remind me of the tea in five minutes');
    expect(end.failure, isNull);
    expect(end.text, 'I will remind you.');
    expect(phone.plannedNotices.kept.single.title, 'Tea');

    final request = model.requests.first;
    expect(request.tools.map((tool) => tool.name), contains('notify'));
    expect(request.tools.length, lessThanOrEqualTo(5));
    // Four characters make a token, and most of the 4000 have to stay free.
    final length = [
      request.system.length,
      for (final tool in request.tools)
        tool.name.length + tool.description.length + tool.parametersJson.length,
    ].reduce((a, b) => a + b);
    expect(length ~/ 4, lessThan(1700));
  });

  test('says what to do while it is turned off', () async {
    await node.runtime.models.connect(phoneProviderId);
    model.state = const PhoneModelState(
      id: 'apple-intelligence',
      name: 'Apple Intelligence',
      readiness: PhoneModelReadiness.off,
      contextWindow: 4096,
    );
    final end = await ask('Hello');
    expect(end.failure!.code, phoneModelOffCode);
    expect(model.requests, isEmpty);
    await expectLater(
      node.runtime.models.check(phoneProviderId),
      throwsA(isA<LlmException>()),
    );
  });

  test('the app hears when the phone has it', () async {
    model.state = null;
    host.status = host.status;
    expect(
      node.runtime.models.providers.map((view) => view.id),
      isNot(contains(phoneProviderId)),
    );
    final news = node.runtime.events.firstWhere(
      (event) => event is CatalogChanged && event.catalog == Catalog.models,
    );
    model.state = FakePhoneModel.built;
    host.status = host.status;
    await news;
    expect(
      node.runtime.models.providers.map((view) => view.id),
      contains(phoneProviderId),
    );
  });
}
