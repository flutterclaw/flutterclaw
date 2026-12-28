import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/node/broker.dart';
import 'package:fc_gateway/src/openclaw/node/command_policy.dart';
import 'package:fc_gateway/src/openclaw/node/invoker.dart';
import 'package:fc_gateway/src/openclaw/node/tool.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'nodes.dart';

/// The bytes of a one pixel JPEG are not needed: any bytes will do.
final String _picture = base64Encode([0xff, 0xd8, 0xff, 0xd9]);

void main() {
  late TestRuntime phone;
  late Nodes nodes;
  late NodesTool tool;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    // The camera is off until the owner allows it.
    nodes = Nodes(
      phone.runtime.storage,
      policy: () => const CommandPolicy(allow: {'camera.snap'}),
    );
    final binding = NodesBinding()
      ..current = (
        registry: nodes.registry,
        invoker: NodeInvoker(nodes.registry, nodes.clock),
      );
    tool = NodesTool(binding, phone.runtime.media);
    phone.runtime.tools.register(tool);
    addTearDown(nodes.registry.close);
  });

  ToolView offered() => phone.runtime.tools
      .toolsOf('default')
      .singleWhere((view) => view.descriptor.name == 'nodes');

  FakeLink android() {
    final link = nodes.join(
      'pixel',
      androidConnect,
      isPairedWithoutAsking: true,
    );
    return link
      ..answer = (command, _) => switch (command) {
        'camera.snap' => NodeReply.ok(
          jsonEncode({
            'format': 'jpg',
            'base64': _picture,
            'width': 1,
            'height': 1,
          }),
        ),
        _ => const NodeReply.ok('{"battery":{"level":0.8}}'),
      };
  }

  /// Runs one call of the model, approving what has to be approved.
  Future<List<ApprovalPrompt>> ask(Map<String, Object?> arguments) async {
    final asked = <ApprovalPrompt>[];
    final watch = phone.runtime.events.listen((event) {
      if (event is PromptOpened) {
        if (event.prompt case final ApprovalPrompt prompt) {
          asked.add(prompt);
          phone.runtime.interactions.approve(
            prompt.id,
            ApprovalChoice.once,
            by: Principal.owner,
          );
        }
      }
    });
    phone.model
      ..calls('nodes', arguments)
      ..says('Done.');
    await phone.ask('Use the phone');
    await watch.cancel();
    return asked;
  }

  /// What the last tool call returned to the model.
  ToolResultPart returned() => phone.model.requests.last.messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last;

  String result() =>
      returned().parts.whereType<TextPart>().map((part) => part.text).join();

  test('is offered only while a node with a command is connected', () {
    expect(offered().isAvailable, isFalse);

    final link = nodes.join('pixel', androidConnect);
    expect(offered().isAvailable, isFalse, reason: 'not approved yet');

    nodes.registry.approve(
      nodes.registry.store.find('pixel')!.pending!.requestId,
    );
    expect(offered().isAvailable, isTrue);

    nodes.registry.disconnected(link.connId);
    expect(offered().isAvailable, isFalse);
  });

  test('each command has its own risk', () {
    ToolRisk risk(Map<String, Object?> arguments) => tool.riskOf(arguments);

    expect(risk({'action': 'status'}), ToolRisk.read);
    expect(risk({'action': 'camera_snap'}), ToolRisk.readPrivate);
    expect(risk({'action': 'location_get'}), ToolRisk.readPrivate);
    expect(risk({'action': 'notify'}), ToolRisk.outbound);
    expect(
      risk({'action': 'invoke', 'invokeCommand': 'sms.send'}),
      ToolRisk.outbound,
    );
    expect(
      risk({'action': 'invoke', 'invokeCommand': 'something.new'}),
      ToolRisk.control,
    );
    expect(
      tool.describe({'action': 'camera_snap'}, const Phrases()).action,
      'Run camera.snap on a connected device',
    );
    android();
    expect(
      tool.describe({'action': 'camera_snap'}, const Phrases()).scope,
      'nodes:camera.snap@pixel',
    );
  });

  test('the model reads what a device answers', () async {
    final link = android();

    await ask({'action': 'device_status', 'node': 'lab pixel'});

    expect(link.requests.single['command'], 'device.status');
    expect(result(), contains('"level":0.8'));
  });

  test('a photo reaches the model as a picture, not as text', () async {
    android();

    await ask({'action': 'camera_snap', 'facing': 'back'});

    expect(result(), contains('camera-back.jpg from Lab Pixel (1x1)'));
    expect(result(), isNot(contains(_picture)));
    final picture = returned().parts.whereType<MediaPart>().single;
    expect(picture.mimeType, 'image/jpeg');
    expect(picture.blob.bytes, 4);
  });

  test('a command of another action is sent to it', () async {
    final link = android();

    await ask({'action': 'invoke', 'invokeCommand': 'camera.snap'});

    expect(link.requests, isEmpty);
    expect(result(), contains('use action="camera_snap"'));
  });

  test('a refusal of the gateway is told to the model', () async {
    android();

    await ask({'action': 'invoke', 'invokeCommand': 'canvas.present'});

    expect(result(), contains('is not in the allowlist for platform'));
    expect(result(), contains('agent=default node=Lab Pixel action=invoke'));
  });

  test('two devices of the same name are told apart by their ids', () async {
    android();
    final second = nodes.join(
      'pixel-of-anna',
      androidConnect,
      isPairedWithoutAsking: true,
    )..answer = (_, _) => const NodeReply.ok('{"battery":{"level":0.3}}');

    final arguments = {'action': 'device_status', 'node': 'Lab Pixel'};
    expect(
      tool.describe(arguments, const Phrases()).action,
      'Run device.status on Lab Pixel',
    );
    await ask(arguments);
    expect(
      result(),
      contains(
        'name one connected node (Lab Pixel (pixel), Lab Pixel (pixel-of))',
      ),
    );
    expect(second.requests, isEmpty);

    arguments['node'] = 'Lab Pixel (pixel-of)';
    expect(
      tool.describe(arguments, const Phrases()).action,
      'Run device.status on Lab Pixel (pixel-of)',
    );
    await ask(arguments);
    expect(result(), contains('0.3'));
  });
}
