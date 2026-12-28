import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

/// The platform a node says it runs on, which decides what it may be asked.
enum NodePlatform { ios, watchos, android, macos, windows, linux, unknown }

/// The platform and device family strings, read as the reference reads them.
/// A platform label that does not fit its family counts as unknown.
NodePlatform nodePlatformOf(String? platform, String? deviceFamily) {
  final raw = (platform ?? '').trim().toLowerCase();
  final family = (deviceFamily ?? '').trim().toLowerCase();
  if (raw.isEmpty) {
    for (final rule in _rules) {
      if (rule.families.any(family.contains)) return rule.platform;
    }
    return NodePlatform.unknown;
  }
  for (final rule in _rules) {
    if (rule.platform.name != raw) continue;
    return rule.families.contains(family) ||
            (family.isEmpty && rule.allowsNoFamily)
        ? rule.platform
        : NodePlatform.unknown;
  }
  for (final rule in _rules) {
    if ((rule.label?.hasMatch(raw) ?? false) &&
        rule.families.contains(family)) {
      return rule.platform;
    }
  }
  return NodePlatform.unknown;
}

final List<
  ({
    NodePlatform platform,
    List<String> families,
    RegExp? label,
    bool allowsNoFamily,
  })
>
_rules = [
  (
    platform: NodePlatform.ios,
    families: const ['iphone', 'ipad', 'ios'],
    label: RegExp(r'^(?:ios|ipados) \d+(?:\.\d+){0,2}$'),
    allowsNoFamily: true,
  ),
  (
    platform: NodePlatform.watchos,
    families: const ['apple watch', 'watchos'],
    label: RegExp(r'^watchos \d+(?:\.\d+){0,2}$'),
    allowsNoFamily: false,
  ),
  (
    platform: NodePlatform.android,
    families: const ['android'],
    label: RegExp(r'^android \d+(?: \(sdk \d+\))?$'),
    allowsNoFamily: true,
  ),
  (
    platform: NodePlatform.macos,
    families: const ['mac'],
    label: RegExp(r'^macos \d+(?:\.\d+){0,2}$'),
    allowsNoFamily: false,
  ),
  (
    platform: NodePlatform.windows,
    families: const ['windows'],
    label: null,
    allowsNoFamily: false,
  ),
  (
    platform: NodePlatform.linux,
    families: const ['linux'],
    label: null,
    allowsNoFamily: false,
  ),
];

/// Commands that are refused unless the owner names them in
/// `gateway.nodes.commands.allow`.
const Set<String> dangerousNodeCommands = {
  'camera.snap',
  'camera.clip',
  'camera.ptz.control',
  'screen.record',
  'contacts.add',
  'calendar.add',
  'reminders.add',
  'sms.send',
  'sms.search',
  'health.summary',
};

/// Commands that only the reference gateway itself may send.
bool isPrivateNodeCommand(String command) =>
    command.startsWith('worker.') || command == 'node.update.v1';

const List<String> _location = ['location.get'];
const List<String> _device = ['device.info', 'device.status'];
const List<String> _contactsCalendar = ['contacts.search', 'calendar.events'];
const List<String> _personal = [
  'reminders.list',
  'photos.latest',
  'motion.activity',
  'motion.pedometer',
];
const List<String> _talk = [
  'talk.ptt.start',
  'talk.ptt.stop',
  'talk.ptt.cancel',
  'talk.ptt.once',
];
const List<String> _system = [
  'system.run.prepare',
  'system.run',
  'system.which',
  'system.execApprovals.get',
  'system.execApprovals.set',
  'fs.listDir',
  'terminal.upload',
  'system.notify',
  'browser.proxy',
  'browser.proxy.upload.v1',
  'mcp.tools.call.v1',
  'agent.cli.claude.run.v1',
];
const List<String> _desktopScreen = [
  'screen.snapshot',
  'worker.desktop.stream.v1',
];
const List<String> _desktop = [..._system, ..._desktopScreen, 'computer.act'];

/// Desktop commands that reach into the host. A desktop node may run them once
/// the owner approved that it offers them.
final Set<String> _desktopHost = {
  for (final command in _system)
    if (command != 'system.notify') command,
  ..._desktopScreen,
};

const Map<NodePlatform, List<String>> _defaults = {
  NodePlatform.ios: [
    'camera.list',
    ..._location,
    ..._device,
    ..._contactsCalendar,
    ..._personal,
    'system.notify',
  ],
  NodePlatform.watchos: [..._device, 'system.notify'],
  NodePlatform.android: [
    'camera.list',
    ..._location,
    'notifications.list',
    'notifications.actions',
    'system.notify',
    ..._device,
    'device.permissions',
    'device.health',
    'device.apps',
    ..._contactsCalendar,
    'callLog.search',
    ..._personal,
    'mobile.ui.observe',
    'mobile.ui.act',
  ],
  NodePlatform.macos: [
    'camera.list',
    'camera.ptz.status',
    ..._location,
    ..._device,
    'device.apps',
    ..._contactsCalendar,
    ..._personal,
    ..._desktop,
  ],
  NodePlatform.linux: _desktop,
  NodePlatform.windows: ['camera.list', ..._location, ..._device, ..._desktop],
  NodePlatform.unknown: ['camera.list', ..._location, 'system.notify'],
};

/// What the reference's Linux plugin adds for a Linux node host.
const List<String> _linuxExtra = ['camera.list', 'location.get'];

const Map<String, Set<String>> _capabilityFamilies = {
  'camera': {
    'camera.list',
    'camera.ptz.status',
    'camera.snap',
    'camera.clip',
    'camera.ptz.control',
  },
  'computer': {'computer.act'},
  'location': {'location.get'},
  'screen': {'screen.snapshot', 'worker.desktop.stream.v1', 'screen.record'},
};

/// Why a command cannot be sent to a node, in the words of the reference.
enum CommandRefusal {
  notAllowlisted('command not allowlisted'),
  notDeclared('command not declared by node'),
  noneDeclared('node did not declare commands');

  const CommandRefusal(this.token);

  /// `error.details.reason` on the wire.
  final String token;
}

/// What the policy looks at.
@immutable
final class NodeTraits {
  const NodeTraits({
    this.platform,
    this.deviceFamily,
    this.caps = const [],
    this.commands = const [],
  });

  final String? platform;
  final String? deviceFamily;
  final List<String> caps;

  /// What the node offers.
  final List<String> commands;

  NodePlatform get id => nodePlatformOf(platform, deviceFamily);

  bool get _isDesktop => switch (id) {
    NodePlatform.macos || NodePlatform.windows || NodePlatform.linux => true,
    _ => false,
  };
}

/// Which commands the gateway lets through to which kind of device: the
/// defaults of the reference, plus and minus what the owner configured.
@immutable
final class CommandPolicy {
  const CommandPolicy({this.allow = const {}, this.deny = const {}});

  /// Reads `gateway.nodes.commands.allow` and `.deny`.
  factory CommandPolicy.of(ConfigService config) {
    Set<String> names(String list) =>
        switch (config.value('gateway.nodes.commands.$list')) {
          final List<Object?> values => {
            for (final value in values)
              if (value is String && value.trim().isNotEmpty) value.trim(),
          },
          _ => const {},
        };
    return CommandPolicy(allow: names('allow'), deny: names('deny'));
  }

  final Set<String> allow;
  final Set<String> deny;

  /// What a node may be approved for.
  Set<String> declarable(NodeTraits node) => _allowlist(node, pairing: true);

  /// What may be sent now. [NodeTraits.commands] must be the approved ones: a
  /// desktop node gets host commands only for what was approved.
  Set<String> invokable(NodeTraits node) => _allowlist(node, pairing: false);

  Set<String> _allowlist(NodeTraits node, {required bool pairing}) {
    final platform = node.id;
    final desktop = node._isDesktop;
    final result = <String>{
      for (final command in _defaults[platform]!)
        if (pairing || !desktop || !_desktopHost.contains(command)) command,
      if (platform == NodePlatform.linux) ..._linuxExtra,
      if (platform == NodePlatform.ios &&
          (node.deviceFamily ?? '').trim().toLowerCase() == 'iphone') ...[
        'watch.status',
        'watch.notify',
      ],
      if (node.caps.any((cap) => cap.trim().toLowerCase() == 'talk') ||
          node.commands.any((c) => c.trim().toLowerCase().startsWith('talk.')))
        ..._talk,
      if (desktop)
        for (final command in node.commands)
          if (_desktopHost.contains(command.trim())) command.trim(),
      ...allow,
    };
    for (final command in deny) {
      // A denied dangerous command can still be approved, so that lifting the
      // block needs no second approval.
      if (!pairing || !dangerousNodeCommands.contains(command)) {
        result.remove(command);
      }
    }
    result.removeWhere(isPrivateNodeCommand);
    return result;
  }

  /// What of [commands] stays off without a word of the owner, and whether it was
  /// said.
  Map<String, bool> sensitiveAmong(Iterable<String> commands) => {
    for (final command in commands)
      if (dangerousNodeCommands.contains(command))
        command: allow.contains(command) && !deny.contains(command),
  };

  /// The setting `gateway.nodes.commands` after the owner decided on [command].
  JsonMap deciding(String command, {required bool isAllowed}) => {
    'allow': [
      for (final name in allow)
        if (name != command) name,
      if (isAllowed) command,
    ],
    if (isAllowed && deny.contains(command))
      'deny': [
        for (final name in deny)
          if (name != command) name,
      ],
  };

  /// Null when [command] may be sent to the node.
  CommandRefusal? refusalOf(String command, NodeTraits node) {
    if (isPrivateNodeCommand(command) || !invokable(node).contains(command)) {
      return CommandRefusal.notAllowlisted;
    }
    if (node.commands.isEmpty) return CommandRefusal.noneDeclared;
    return node.commands.contains(command) ? null : CommandRefusal.notDeclared;
  }

  /// The sentence the reference sends with a refusal. [isAwaitingApproval]
  /// says that the node offers the command and the owner has not answered.
  String explain(
    CommandRefusal refusal,
    String command,
    String? platform, {
    bool isAwaitingApproval = false,
  }) {
    const lead = 'node command not allowed:';
    final system = platform ?? 'unknown';
    return switch (refusal) {
      CommandRefusal.notDeclared =>
        '$lead the node (platform: $system) does not support "$command"',
      CommandRefusal.noneDeclared when isAwaitingApproval =>
        "$lead the node's declared command surface is pending approval; run "
            '`openclaw nodes pending`, then `openclaw nodes approve '
            '<requestId>`',
      CommandRefusal.noneDeclared =>
        '$lead the node did not declare any supported commands',
      CommandRefusal.notAllowlisted when command.startsWith('talk.') =>
        '$lead "$command" requires a trusted Talk-capable node',
      CommandRefusal.notAllowlisted when deny.contains(command) =>
        '$lead "$command" is blocked by gateway.nodes.commands.deny',
      CommandRefusal.notAllowlisted
          when dangerousNodeCommands.contains(command) =>
        '$lead "$command" requires explicit gateway.nodes.commands.allow opt-in',
      CommandRefusal.notAllowlisted =>
        '$lead "$command" is not in the allowlist for platform "$system"',
    };
  }

  /// The capabilities [command] belongs to.
  static Set<String> capsOf(String command) => {
    for (final MapEntry(key: cap, value: family) in _capabilityFamilies.entries)
      if (family.contains(command)) cap,
  };

  /// Drops a capability whose commands were all held back.
  static List<String> fulfilledCaps(
    List<String> caps, {
    required Set<String> admitted,
    required Set<String> withheld,
  }) => [
    for (final cap in caps)
      if (_capabilityFamilies[cap] case final family?
          when withheld.any(family.contains) && !admitted.any(family.contains))
        ...const <String>[]
      else
        cap,
  ];
}

/// The scopes an operator needs to approve a node that offers [commands].
List<String> pairApprovalScopes(Iterable<String> commands) {
  const admin = {
    'browser.proxy',
    'browser.proxy.upload.v1',
    'fs.listDir',
    'terminal.upload',
    'system.run.prepare',
    'system.run',
    'system.which',
    'system.execApprovals.get',
    'system.execApprovals.set',
  };
  return [
    'operator.pairing',
    if (commands.any(admin.contains))
      'operator.admin'
    else if (commands.isNotEmpty)
      'operator.write',
  ];
}

/// Commands whose use needs `operator.admin` on top of the usual write scope.
bool isAdminOnlyNodeCommand(String command) => const {
  'browser.proxy',
  'browser.proxy.upload.v1',
  'fs.listDir',
  'terminal.upload',
}.contains(command);
