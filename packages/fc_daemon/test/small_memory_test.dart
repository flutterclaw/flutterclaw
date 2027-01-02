import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakePhoneModel;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What a model that works on the phone can do when the user asks it to
/// remember something, with the real tools in windows of different sizes.
void main() {
  Future<PhoneModelRequest> firstRequest({
    required bool isAndroid,
    required int window,
  }) async {
    final home = Directory.systemTemp.createTempSync('fc_small_');
    addTearDown(() => home.deleteSync(recursive: true));
    final phone = FakePhone(isAndroid: isAndroid);
    final tools = PhoneTools(phone, tools: deviceTools());
    final model = FakePhoneModel(
      state: PhoneModelState(
        id: 'built-in',
        name: 'Built-in',
        readiness: PhoneModelReadiness.ready,
        contextWindow: window,
      ),
    );
    final host = FakeHost(
      tools: tools.tools,
      status: DeviceStatus(
        platform: isAndroid ? 'android' : 'ios',
        timeZone: 'Europe/Berlin',
      ),
    )..phoneModel = model;
    host.tools
      ..handler = tools.run
      ..describer = tools.describe;
    final node = await LocalNode.start(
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
    final runtime = node.runtime;
    await runtime.models.connect(phoneProviderId);
    final session = await runtime.sessions.create(
      const NewSession(requestId: 'r1'),
      by: Principal.owner,
    );
    final end = runtime.events.firstWhere(
      (event) => event is TurnCompleted && event.sessionId == session.id,
    );
    await runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 's1',
        text: 'Remember that I am allergic to nuts.',
      ),
      by: Principal.owner,
    );
    await end;
    return model.requests.first;
  }

  for (final isAndroid in [true, false]) {
    for (final window in [4096, 8192, 32768]) {
      test('${isAndroid ? 'Android' : 'an iPhone'} with a window of $window '
          'has the memory', () async {
        final request = await firstRequest(
          isAndroid: isAndroid,
          window: window,
        );
        final names = {for (final tool in request.tools) tool.name};
        expect(
          names,
          containsAll(['notify', 'calendar', 'web_search', 'memory']),
        );
        expect(names.length, lessThanOrEqualTo(5));
        expect(request.system, isNot(contains('You cannot save anything')));
      });
    }
  }
}
