import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/phone/everyday.dart';
import 'package:fc_phone/src/phone/screen_control.dart';
import 'package:fc_phone/testing.dart';

import 'screen_kit.dart';

/// Two apps that behave like real ones, for an errand: read in the chat with
/// Vera where she is, ask the map how long it takes, and answer her.
final class Errand {
  Errand(this.phone) {
    phone.apps.installed
      ..clear()
      ..addAll(const [
        PhoneApp(id: chat, name: 'Chat'),
        PhoneApp(id: maps, name: 'Google Maps'),
      ]);
    phone.apps.onOpen = _open;
    phone.screen
      ..onAct = _act
      ..onWait = _load;
  }

  static const String chat = 'com.chat';
  static const String maps = 'com.google.android.apps.maps';
  static const String address = 'Kantstraße 12, Berlin';
  static const String answer = 'On my way, 23 minutes';

  /// What a model that plans ahead calls, one list for each of its answers.
  static const List<JsonMap> calls = [
    {
      'action': 'open_app',
      'apps': ['Chat', 'Google Maps'],
      'people': ['Vera'],
      'task': 'Tell Vera when you arrive',
    },
    {
      'action': 'do',
      'steps': [
        {'action': 'tap', 'find': 'Search'},
        {'action': 'type', 'text': 'Vera'},
        {'action': 'tap', 'find': 'Vera'},
      ],
    },
    {
      'action': 'do',
      'steps': [
        {'action': 'open_app', 'app': 'Google Maps'},
        {'action': 'tap', 'find': 'Search here'},
        {'action': 'type', 'text': address, 'enter': true},
        {'action': 'wait', 'until': 'Directions'},
        {'action': 'tap', 'find': 'Directions'},
        {'action': 'wait', 'until': 'min'},
      ],
    },
    {
      'action': 'do',
      'steps': [
        {'action': 'open_app', 'app': 'Chat'},
        {'action': 'type', 'find': 'Message', 'text': answer},
        {'action': 'tap', 'find': 'Send'},
      ],
    },
  ];

  final FakePhone phone;

  /// Whether the answer is in the chat.
  bool isDone = false;
  String _chatPage = 'list';
  String _mapPage = 'map';
  String _written = '';

  void _open(String id) {
    _written = '';
    _show(id);
  }

  void _act(PhoneCall call) {
    final isChat = phone.screen.view.appId == chat;
    final element = call.arguments['element'];
    switch ((call.name, element)) {
      case ('screen.tapElement', _search):
        isChat ? _chatPage = 'search' : _mapPage = 'search';
      case ('screen.type', _):
        _written = call.arguments['text']! as String;
        if (_chatPage == 'search' && isChat) _chatPage = 'found';
      case ('screen.tapElement', _vera) when isChat:
        _chatPage = 'vera';
        _written = '';
      case ('screen.press', _):
        _mapPage = 'searching';
      case ('screen.tapElement', _directions) when !isChat:
        _mapPage = 'routing';
      case ('screen.tapElement', _send) when isChat && _written == answer:
        isDone = true;
        _written = '';
      default:
    }
    _show(isChat ? chat : maps);
  }

  void _load() {
    _mapPage = switch (_mapPage) {
      'searching' => 'place',
      'routing' => 'route',
      final page => page,
    };
    _show(maps);
  }

  void _show(String app) => phone.screen.view = page(
    app == chat ? _chat() : _map(),
    appId: app,
    app: app == chat ? 'Chat' : 'Maps',
    window: '$app$_chatPage$_mapPage'.hashCode & 0xffff,
  );

  static const int _search = 1;
  static const int _send = 2;
  static const int _directions = 3;
  static const int _vera = 40;

  static const List<String> _names = [
    'Ana', 'Ben', 'Family', 'Carla', 'Dentist', 'Emil', 'Football', //
    'Vera', 'Greta', 'Hugo', 'Ines', 'Jan',
  ];

  List<ScreenElement> _chat() => switch (_chatPage) {
    'list' => [
      words(10, 'Chats'),
      button(_search, 'Search', y: 100),
      button(11, 'More options', y: 100),
      for (final (i, name) in _names.indexed)
        ..._row(100 + i * 5, name, '9:${10 + i}', 'See you on day ${i + 1}', i),
      button(12, 'New chat', y: 2100),
    ],
    'search' || 'found' => [
      button(13, 'Navigate up', y: 100),
      _field(14, 'Search', y: 100),
      if (_chatPage == 'found') ..._row(_vera, 'Vera', '9:17', 'I am here', 1),
    ],
    _ => [
      button(13, 'Navigate up', y: 100),
      words(15, 'Vera'),
      button(16, 'Video call', y: 100),
      button(17, 'Voice call', y: 100),
      for (var i = 0; i < 12; i++)
        words(20 + i, 'Message number ${i + 1} of this morning', y: 200 + i),
      words(33, 'I am at $address', y: 1900),
      if (isDone) words(34, answer, y: 2000),
      _field(18, 'Message', y: 2200),
      button(19, 'Attach', y: 2200),
      button(_send, 'Send', y: 2200),
    ],
  };

  List<ScreenElement> _map() => switch (_mapPage) {
    'map' => [
      button(_search, 'Search here', y: 100),
      for (final (i, name) in [
        'Restaurants', 'Coffee', 'Petrol', 'Hotels', 'Layers', //
        'Your location', 'Explore', 'You', 'Contribute',
      ].indexed)
        button(50 + i, name, y: 300 + i * 150),
    ],
    'search' => [
      _field(14, 'Search here', y: 100),
      for (var i = 0; i < 6; i++)
        ..._row(60 + i * 5, 'Recent place $i', 'Berlin', '${i + 1} km', i),
    ],
    'searching' || 'routing' => [words(70, 'Loading'), words(71, address)],
    'place' => [
      words(71, address),
      button(_directions, 'Directions', y: 1500),
      for (final (i, name) in ['Save', 'Share', 'Send to phone'].indexed)
        button(73 + i, name, y: 1500),
      for (var i = 0; i < 6; i++) words(80 + i, 'About this place $i'),
    ],
    _ => [
      words(71, address),
      for (final (i, way) in ['23 min', '41 min', '1 h 12'].indexed)
        button(90 + i, way, y: 500 + i * 100),
      words(95, 'Fastest route, the usual traffic', y: 1500),
      button(96, 'Start', y: 2200),
    ],
  };

  ScreenElement _field(int id, String name, {required int y}) => field(
    id,
    name,
    y: y,
    isFocused: true,
    text: _written.isEmpty ? null : _written,
  );

  /// The row of a list: one thing that can be touched, with words in it.
  static List<ScreenElement> _row(
    int id,
    String name,
    String side,
    String text,
    int at,
  ) => [
    button(
      id,
      null,
      y: 300 + at * 140,
      width: 1080,
      height: 130,
      inside: [name, side, text],
    ),
  ];
}
