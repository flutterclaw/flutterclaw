import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/phone/everyday.dart';
import 'package:fc_phone/src/phone/screen_control.dart';
import 'package:fc_phone/src/tools/screen/agent_chats.dart';
import 'package:fc_phone/src/tools/screen/screen_tool.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolResult;

import '../web/tool_kit.dart';

ScreenElement button(
  int id,
  String? text, {
  int x = 540,
  int y = 1000,
  int width = 200,
  int height = 100,
  int layer = 0,
  List<String> inside = const [],
  String? resource,
}) => ScreenElement(
  id: id,
  kind: 'button',
  x: x,
  y: y,
  width: width,
  height: height,
  layer: layer,
  text: text,
  inside: inside,
  resource: resource,
  isClickable: true,
);

ScreenElement field(
  int id,
  String name, {
  String? text,
  int y = 2200,
  bool isFocused = false,
}) => ScreenElement(
  id: id,
  kind: 'text field',
  x: 400,
  y: y,
  width: 700,
  height: 100,
  description: name,
  text: text,
  isEditable: true,
  isClickable: true,
  isFocused: isFocused,
);

ScreenElement words(int id, String text, {int y = 100, int layer = 0}) =>
    ScreenElement(
      id: id,
      kind: 'text',
      x: 400,
      y: y,
      width: 400,
      height: 60,
      layer: layer,
      text: text,
    );

ScreenView page(
  List<ScreenElement> elements, {
  String appId = 'com.chat',
  String app = 'Chat',
  int window = 0,
  int width = 1080,
  int height = 2400,
  bool isDialog = false,
  List<({String id, String name})> windowApps = const [],
  AppCare? care,
}) => ScreenView(
  appId: appId,
  app: app,
  width: width,
  height: height,
  elements: elements,
  window: window,
  isDialog: isDialog,
  windowApps: windowApps,
  cares: {appId: ?care},
);

/// The tool on a phone with a chat that the user has allowed.
final class ScreenKit {
  /// [agentChats] are the names under which agents of this phone answer.
  ScreenKit({Set<String> agentChats = const {}})
    : kit = ToolKit([
        ScreenTool(
          echo: Duration.zero,
          agentChats: AgentChats(() => agentChats),
        ),
      ]) {
    phone.apps.installed
      ..clear()
      ..addAll(const [
        PhoneApp(id: 'com.chat', name: 'Chat'),
        PhoneApp(id: 'com.google.android.apps.maps', name: 'Google Maps'),
        PhoneApp(id: 'com.android.settings', name: 'Settings'),
      ]);
  }

  final ToolKit kit;

  FakePhone get phone => kit.phone;
  FakeScreen get screen => phone.screen;

  /// Opens the chat, which shows [elements].
  Future<ToolResult> open(List<ScreenElement> elements) {
    screen.view = page(elements);
    return call('open_app', {
      'app': 'Chat',
      'people': ['Vera'],
      'task': 'Answer Vera',
    });
  }

  Future<ToolResult> call(String action, [JsonMap more = const {}]) =>
      kit.call('screen', {'action': action, ...more});

  Future<ToolResult> row(List<JsonMap> steps) => call('do', {'steps': steps});

  /// What was done on the screen, without the looks and waits.
  List<String> get deeds => [
    for (final call in phone.calls)
      if (_deeds[call.name] case final name?)
        '$name ${call.arguments.values.where((it) => it != null && it != false).join(' ')}'
            .trim(),
  ];

  static const Map<String, String> _deeds = {
    'apps.open': 'open',
    'screen.tapElement': 'tap',
    'screen.touch': 'touch',
    'screen.type': 'type',
    'screen.scroll': 'scroll',
    'screen.press': 'press',
    'screen.openLink': 'link',
  };
}
