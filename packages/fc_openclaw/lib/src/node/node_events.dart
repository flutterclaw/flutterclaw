import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Something a node reports to the gateway by itself.
@immutable
sealed class NodeEvent {
  const NodeEvent();

  String get name;

  JsonMap toPayload();
}

/// Why the phone reports that it is alive.
enum AliveTrigger {
  background('background'),
  silentPush('silent_push'),
  backgroundRefresh('bg_app_refresh'),
  significantLocation('significant_location'),
  manual('manual'),
  connect('connect');

  const AliveTrigger(this.wire);

  final String wire;
}

/// Shows people when the phone was last seen. The gateway ignores more than
/// one a minute; every ten minutes is enough.
final class NodeAlive extends NodeEvent {
  const NodeAlive(this.trigger, {this.sentAt});

  final AliveTrigger trigger;
  final DateTime? sentAt;

  @override
  String get name => 'node.presence.alive';

  @override
  JsonMap toPayload() => {
    'trigger': trigger.wire,
    'sentAtMs': ?sentAt?.millisecondsSinceEpoch,
  };
}

/// Load of the phone, for the gateway's list of nodes.
final class NodeHostStats extends NodeEvent {
  const NodeHostStats({
    required this.cpuCount,
    required this.memoryTotalBytes,
    required this.memoryFreeBytes,
    this.diskTotalBytes,
    this.diskAvailableBytes,
  });

  final int cpuCount;
  final int memoryTotalBytes;
  final int memoryFreeBytes;

  /// Sent only together with [diskAvailableBytes].
  final int? diskTotalBytes;
  final int? diskAvailableBytes;

  @override
  String get name => 'node.host.stats';

  @override
  JsonMap toPayload() {
    final hasDisk = diskTotalBytes != null && diskAvailableBytes != null;
    return {
      'cpuCount': cpuCount.clamp(1, 4096),
      'memoryTotalBytes': memoryTotalBytes,
      // More free than total memory makes the gateway refuse the report.
      'memoryFreeBytes': memoryFreeBytes.clamp(0, memoryTotalBytes),
      if (hasDisk) 'diskTotalBytes': diskTotalBytes,
      if (hasDisk) 'diskAvailableBytes': diskAvailableBytes,
    };
  }
}

/// Words the user spoke to the phone; starts a turn of the agent.
final class NodeTranscript extends NodeEvent {
  const NodeTranscript(this.text, {required this.eventId, this.sessionKey});

  /// At most 20 000 characters.
  final String text;

  /// Lets the gateway drop a repetition.
  final String eventId;
  final String? sessionKey;

  @override
  String get name => 'voice.transcript';

  @override
  JsonMap toPayload() => {
    'text': text,
    'eventId': eventId,
    'sessionKey': ?sessionKey,
  };
}

/// Content shared with the app; starts a turn of the agent.
final class NodeAgentRequest extends NodeEvent {
  const NodeAgentRequest(this.message, {this.sessionKey, this.key});

  final String message;
  final String? sessionKey;

  /// Lets the gateway drop a repetition.
  final String? key;

  @override
  String get name => 'agent.request';

  @override
  JsonMap toPayload() => {
    'message': message,
    'sessionKey': ?sessionKey,
    'key': ?key,
  };
}

/// A notification of another app came or went. Forward these only for apps the
/// user has chosen.
final class NodeNotificationChanged extends NodeEvent {
  const NodeNotificationChanged({
    required this.key,
    required this.isPosted,
    this.packageName,
    this.title,
    this.text,
    this.sessionKey,
  });

  final String key;
  final bool isPosted;
  final String? packageName;
  final String? title;
  final String? text;
  final String? sessionKey;

  @override
  String get name => 'notifications.changed';

  @override
  JsonMap toPayload() => {
    'change': isPosted ? 'posted' : 'removed',
    'key': key,
    'sessionKey': ?sessionKey,
    'packageName': ?packageName,
    'title': ?title,
    'text': ?text,
  };
}
