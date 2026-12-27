import 'package:fc_core/fc_core.dart';

/// What the server announces in its first frame.
final class HermesReady {
  const HermesReady({
    this.isCanonical = false,
    this.supportsHello = false,
    this.hasHeartbeat = false,
    this.sendsChangeEvents = false,
    this.supportsReplayPaging = false,
    this.hasReplySurface = false,
    this.replayEpoch,
    this.raw = const {},
  });

  factory HermesReady.fromJson(JsonMap json) => HermesReady(
    isCanonical: json.flag('session_authority'),
    supportsHello: json.flag('resumed_handshake'),
    hasHeartbeat: json.flag('heartbeat'),
    sendsChangeEvents: json.flag('change_events'),
    supportsReplayPaging: json.flag('replay_paging'),
    hasReplySurface: json.flag('reply_surface'),
    replayEpoch: json.text('replay_epoch'),
    raw: json,
  );

  /// The server owns the sessions: durable admissions, revisions and
  /// generations. False for servers before that protocol, which offer less.
  final bool isCanonical;
  final bool supportsHello;
  final bool hasHeartbeat;
  final bool sendsChangeEvents;
  final bool supportsReplayPaging;
  final bool hasReplySurface;

  /// Changes whenever the server process restarts.
  final String? replayEpoch;
  final JsonMap raw;
}

/// What the server answered to our capabilities.
final class HermesServerFeatures {
  const HermesServerFeatures({
    this.serverRequests = const {},
    this.declinesNotShown = false,
    this.batchesClarify = false,
    this.tracksActivity = false,
    this.deviceBridge = false,
    this.deviceHardware = false,
    this.deviceProfiles = false,
    this.deviceConnections = false,
    this.deviceAllowlist = false,
  });

  factory HermesServerFeatures.fromJson(JsonMap json) => HermesServerFeatures(
    serverRequests: json.strings('server_requests').toSet(),
    declinesNotShown: json.flag('declines_not_shown'),
    batchesClarify: json.flag('canonical_clarify_batch'),
    tracksActivity: json.flag('client_activity'),
    deviceBridge: json.flag('device_bridge'),
    deviceHardware: json.flag('device_bridge_hardware'),
    deviceProfiles: json.flag('device_bridge_profiles'),
    deviceConnections: json.flag('device_bridge_connections'),
    deviceAllowlist: json.flag('device_bridge_allowlist'),
  );

  /// Request methods the server may send us.
  final Set<String> serverRequests;

  /// The server understands the refusal "this session is not shown here".
  final bool declinesNotShown;

  /// Several questions can come in one request.
  final bool batchesClarify;
  final bool tracksActivity;
  final bool deviceBridge;
  final bool deviceHardware;
  final bool deviceProfiles;
  final bool deviceConnections;
  final bool deviceAllowlist;
}
