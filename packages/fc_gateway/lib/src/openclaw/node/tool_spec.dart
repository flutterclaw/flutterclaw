import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The actions of the `nodes` tool, named as the reference names them.
const List<String> nodeActions = [
  'status',
  'describe',
  'notify',
  'camera_snap',
  'camera_list',
  'camera_clip',
  'photos_latest',
  'screen_record',
  'screen_snapshot',
  'location_get',
  'notifications_list',
  'notifications_action',
  'device_status',
  'device_info',
  'device_permissions',
  'device_health',
  'which',
  'invoke',
];

/// Actions that are one command without arguments of their own.
const Map<String, String> readActions = {
  'camera_list': 'camera.list',
  'notifications_list': 'notifications.list',
  'device_status': 'device.status',
  'device_info': 'device.info',
  'device_permissions': 'device.permissions',
  'device_health': 'device.health',
};

/// Commands `invoke` does not take: they have an action of their own, which
/// handles the pictures and recordings they return.
const Map<String, String> commandsWithOwnAction = {
  'camera.snap': 'camera_snap',
  'camera.clip': 'camera_clip',
  'photos.latest': 'photos_latest',
  'screen.record': 'screen_record',
  'screen.snapshot': 'screen_snapshot',
};

/// Commands the agent may not run at all through this tool.
const Set<String> blockedAgentCommands = {'system.run', 'system.run.prepare'};

const Set<String> _harmless = {
  'device.info',
  'device.status',
  'device.permissions',
  'device.health',
  'camera.list',
  'camera.ptz.status',
  'system.which',
};

const Set<String> _private = {
  'location.get',
  'camera.snap',
  'camera.clip',
  'photos.latest',
  'screen.record',
  'screen.snapshot',
  'notifications.list',
  'contacts.search',
  'calendar.events',
  'reminders.list',
  'callLog.search',
  'sms.search',
  'health.summary',
  'motion.activity',
  'motion.pedometer',
  'mobile.ui.observe',
  'device.apps',
  'talk.ptt.start',
  'talk.ptt.stop',
  'talk.ptt.cancel',
  'talk.ptt.once',
};

const Set<String> _outbound = {
  'system.notify',
  'watch.notify',
  'sms.send',
  'contacts.add',
  'calendar.add',
  'reminders.add',
};

/// How much a node command can do. A command nobody knows controls the device.
ToolRisk riskOfCommand(String command) {
  if (_harmless.contains(command)) return ToolRisk.read;
  if (_private.contains(command)) return ToolRisk.readPrivate;
  if (_outbound.contains(command)) return ToolRisk.outbound;
  return ToolRisk.control;
}

const JsonMap _integer = {'type': 'integer', 'minimum': 0};
const JsonMap _string = {'type': 'string'};

/// What the model may send.
const JsonMap nodesToolParameters = {
  'type': 'object',
  'properties': {
    'action': {'type': 'string', 'enum': nodeActions},
    'node': {
      'type': 'string',
      'description':
          'Node ID, name, or IP. Needed when more than one node is '
          'connected; use status to discover nodes.',
    },
    'title': _string,
    'body': _string,
    'sound': _string,
    'priority': {
      'type': 'string',
      'enum': ['passive', 'active', 'timeSensitive'],
    },
    'delivery': {
      'type': 'string',
      'enum': ['system', 'overlay', 'auto'],
    },
    'facing': {
      'type': 'string',
      'enum': ['front', 'back', 'both'],
      'description': 'camera_snap: front/back/both; camera_clip: front/back.',
    },
    'maxWidth': _integer,
    'quality': {'type': 'number', 'minimum': 0, 'maximum': 1},
    'delayMs': _integer,
    'deviceId': _string,
    'limit': _integer,
    'duration': {'type': 'string', 'description': 'For example "10s".'},
    'durationMs': {'type': 'integer', 'minimum': 0, 'maximum': 300000},
    'includeAudio': {'type': 'boolean'},
    'fps': {'type': 'number', 'minimum': 0},
    'screenIndex': _integer,
    'maxAgeMs': _integer,
    'locationTimeoutMs': _integer,
    'desiredAccuracy': {
      'type': 'string',
      'enum': ['coarse', 'balanced', 'precise'],
    },
    'notificationAction': {
      'type': 'string',
      'enum': ['open', 'dismiss', 'reply'],
    },
    'notificationKey': _string,
    'notificationReplyText': _string,
    'bins': {'type': 'array', 'items': _string},
    'invokeCommand': _string,
    'invokeParamsJson': _string,
    'invokeTimeoutMs': _integer,
  },
  'required': ['action'],
};

const String nodesToolDescription =
    'Discover and control paired devices (nodes): computers, phones, watches. '
    'Use status to find nodes, describe to inspect advertised commands, and '
    'invoke for custom device commands. notify, '
    'camera_snap/camera_list/camera_clip (with audio), photos_latest, '
    'screen_snapshot, screen_record video, location_get, notifications_list + '
    'notifications_action (open/dismiss/reply), '
    'device_status/device_info/device_permissions/device_health, executable '
    'lookup (which + bins), generic invoke.';
