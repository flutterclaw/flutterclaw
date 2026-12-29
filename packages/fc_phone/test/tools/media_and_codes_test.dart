import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/camera/camera_tool.dart';
import 'package:fc_phone/src/tools/everyday/media_tool.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'web/tool_kit.dart';

void main() {
  late FakePhone phone;
  late ToolKit kit;

  setUp(() {
    phone = FakePhone();
    kit = ToolKit([MediaTool(), const CameraTool()], phone: phone);
  });

  test('media moves to a place in what plays', () async {
    await kit.ok('media', {'action': 'seek', 'seconds': 90});
    expect(phone.player.sought, [const Duration(seconds: 90)]);
    final card = await kit.card('media', {'action': 'seek', 'seconds': 90});
    expect(card.action, contains('90 seconds from the start'));
    expect(
      await kit.refused('media', {'action': 'seek'}),
      contains('"seconds"'),
    );
    expect(phone.player.sought, hasLength(1));
  });

  test('on an iPhone media only speaks of what the app itself plays', () async {
    final apple = FakePhone(isAndroid: false);
    final tool = MediaTool().offer(apple)!.descriptor;
    expect(tool.description, isNot(contains('whatever app')));
    final properties = tool.parameters['properties']! as Map;
    final actions = (properties['action'] as Map)['enum'] as List;
    expect(actions, containsAll(['play', 'pause', 'resume', 'stop', 'seek']));
    for (final name in ['next', 'previous']) {
      expect(actions, isNot(contains(name)));
    }
    expect(properties, contains('level'));
    final card = await ToolKit([
      MediaTool(),
    ], phone: apple).card('media', {'action': 'pause'});
    expect(card.explanation, 'This is for what FlutterClaw itself plays.');
    expect(
      (await kit.card('media', {'action': 'pause'})).explanation,
      'This is for whatever app is playing.',
    );
  });

  test('on an iPhone the volume is that of what the app plays', () async {
    final apple = FakePhone(isAndroid: false);
    final own = ToolKit([MediaTool()], phone: apple);
    final before = apple.player.level;
    const call = {'action': 'volume', 'level': 30};
    expect(await own.ok('media', call), '{"level":30}');
    expect((apple.player.ownLevel, apple.player.level), (0.3, before));
    expect(
      (await own.card('media', call)).explanation,
      'This is for what FlutterClaw itself plays. The volume of the phone '
      'stays as it is.',
    );
  });

  test('camera says how long a video may be', () async {
    const call = {'action': 'take', 'video': true, 'seconds': 600};
    await kit.ok('camera', call);
    expect(
      phone.calls.last.arguments['maxLength'],
      const Duration(minutes: 10),
    );
    expect(
      (await kit.card('camera', call)).action,
      contains('At most 600 seconds'),
    );
    expect(
      await kit.refused('camera', {...call, 'seconds': 601}),
      contains('"seconds"'),
    );
  });

  test('camera reads the code in a picture of the workspace', () async {
    File('${kit.workspace.path}/poster.png').writeAsBytesSync([1, 2, 3]);
    final none = await kit.ok('camera', {
      'action': 'read_code',
      'path': 'poster.png',
    });
    expect(none, 'No code was found in this picture.');
    phone.camera.inPictures['poster.png'] = const ScannedCode(
      'https://example.org/tickets',
      format: 'qr',
    );
    final found = await kit.ok('camera', {
      'action': 'read_code',
      'path': 'poster.png',
    });
    expect(found, contains('https://example.org/tickets'));
  });

  test('camera reads no picture from outside the workspace', () async {
    final refused = await kit.refused('camera', {
      'action': 'read_code',
      'path': '../secret.png',
    });
    expect(refused, isNotEmpty);
    expect(await kit.refused('camera', {'action': 'read_code'}), isNotEmpty);
  });
}
