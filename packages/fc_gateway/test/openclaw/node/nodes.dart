import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/node/broker.dart';
import 'package:fc_gateway/src/openclaw/node/command_policy.dart';
import 'package:fc_gateway/src/openclaw/node/link.dart';
import 'package:fc_gateway/src/openclaw/node/registry.dart';
import 'package:fc_gateway/src/openclaw/node/store.dart';
import 'package:fc_gateway/src/openclaw/node/surface.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// What the official Android app sends, as recorded from a real gateway.
const JsonMap androidConnect = {
  'client': {
    'id': 'openclaw-android',
    'displayName': 'Lab Pixel',
    'version': '2026.12.21',
    'platform': 'android',
    'deviceFamily': 'Android',
    'modelIdentifier': 'Google Pixel 10',
    'mode': 'node',
  },
  'caps': [
    'device', 'notifications', 'system', 'talk', 'contacts', 'calendar', //
    'camera', 'location', 'photos', 'motion',
  ],
  'commands': [
    'camera.list', 'camera.snap', 'camera.clip', 'location.get', //
    'device.info', 'device.status', 'device.permissions', 'device.health',
    'device.apps', 'notifications.list', 'notifications.actions',
    'system.notify', 'photos.latest', 'contacts.search', 'contacts.add',
    'calendar.events', 'calendar.add', 'motion.activity', 'motion.pedometer',
    'talk.ptt.start', 'talk.ptt.stop', 'talk.ptt.cancel', 'talk.ptt.once',
  ],
  'permissions': {
    'camera': true,
    'location': true,
    'smsSend': false,
    'photos': true,
    'contactsWrite': false,
  },
};

/// What the official iPhone app sends.
const JsonMap iphoneConnect = {
  'client': {
    'id': 'openclaw-ios',
    'displayName': 'Lab iPhone',
    'version': '2026.12.21',
    'platform': 'iOS 26.1.0',
    'deviceFamily': 'iPhone',
    'modelIdentifier': 'iPhone17,1',
    'mode': 'node',
  },
  'caps': ['screen', 'camera', 'location', 'device', 'talk', 'reminders'],
  'commands': [
    'screen.record', 'system.notify', 'chat.push', 'talk.ptt.start', //
    'camera.list', 'camera.snap', 'location.get', 'device.info',
    'reminders.list', 'reminders.add',
  ],
  'permissions': {'camera': true, 'speechRecognition': false},
};

typedef Sent = ({String event, JsonMap payload});

/// The socket of a node that answers what [answer] says.
final class FakeLink implements NodeLink {
  FakeLink(this.connId);

  @override
  final String connId;

  final List<Sent> sent = [];
  String? closedBecause;

  /// Called for every command. Null leaves it open.
  NodeReply? Function(String command, JsonMap request)? answer;
  NodeRegistry? registry;

  List<JsonMap> get requests => [
    for (final event in sent)
      if (event.event == 'node.invoke.request') event.payload,
  ];

  @override
  void send(String event, JsonMap payload) {
    sent.add((event: event, payload: payload));
    if (event != 'node.invoke.request') return;
    final reply = answer?.call(payload['command']! as String, payload);
    if (reply == null) return;
    scheduleMicrotask(
      () => registry!.broker.complete(connId, payload['id']! as String, reply),
    );
  }

  @override
  void close(String reason) => closedBecause = reason;
}

/// A registry on the storage of a real runtime.
final class Nodes {
  Nodes(KeyValueStore storage, {CommandPolicy Function()? policy, Clock? clock})
    : clock = clock ?? ManualClock() {
    registry = NodeRegistry(
      store: NodeStore(storage),
      policy: policy ?? () => const CommandPolicy(),
      clock: this.clock,
      announce: (event, payload) =>
          announced.add((event: event, payload: payload)),
      random: Random(7),
    );
  }

  final Clock clock;
  late final NodeRegistry registry;
  final List<Sent> announced = [];
  int _connections = 0;

  /// Connects the device [nodeId] with the parameters [connect].
  FakeLink join(
    String nodeId,
    JsonMap connect, {
    bool isPairedWithoutAsking = false,
  }) {
    final link = FakeLink('conn-${_connections++}')..registry = registry;
    registry.connect(
      link,
      NodeDeclaration.ofConnect(nodeId, connect, remoteIp: '192.168.1.20'),
      isPairedWithoutAsking: isPairedWithoutAsking,
    );
    return link;
  }
}
