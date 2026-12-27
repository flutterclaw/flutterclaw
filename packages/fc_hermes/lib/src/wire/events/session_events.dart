part of 'event.dart';

/// Facts about a session changed. Partial: merge it into the known info.
final class SessionInfoEvent extends HermesEvent {
  const SessionInfoEvent(this.info);

  final HermesSessionInfo info;
}

/// Token counts of a session after a model call.
final class SessionUsageEvent extends HermesEvent {
  const SessionUsageEvent(this.usage);

  final HermesUsage usage;
}

/// A session got a new title.
final class SessionTitleEvent extends HermesEvent {
  const SessionTitleEvent(this.title, {required this.sessionId});

  final String title;
  final String sessionId;
}

/// Somebody changed a session: renamed it, switched its model, branched it, …
final class SessionUpdatedEvent extends HermesEvent {
  const SessionUpdatedEvent(this.mutation);

  final HermesMutation mutation;
}

/// How far the server is with loading a long session.
final class SessionResumeProgressEvent extends HermesEvent {
  SessionResumeProgressEvent._(JsonMap json)
    : phase = json.str('phase') ?? '',
      status = json.str('status') ?? '',
      messageCount = json.integer('message_count'),
      message = json.text('message');

  final String phase;

  /// `loading`, `complete` or `failed`.
  final String status;
  final int? messageCount;
  final String? message;
}

/// The server dropped a session from memory. It can be opened again.
final class SessionReclaimedEvent extends HermesEvent {
  const SessionReclaimedEvent({required this.sessionId, required this.reason});

  final String sessionId;
  final String reason;
}

/// What keeps a session working by itself.
final class HermesSessionControl {
  const HermesSessionControl({
    required this.revision,
    this.goal,
    this.loop,
    this.heartbeat,
  });

  factory HermesSessionControl.fromJson(JsonMap json) => HermesSessionControl(
    revision: json.str('revision') ?? '',
    goal: switch (json.object('goal')) {
      null => null,
      final goal => HermesGoal.fromJson(goal),
    },
    loop: json.object('loop'),
    heartbeat: json.object('heartbeat'),
  );

  final String revision;
  final HermesGoal? goal;

  /// A prompt repeated at intervals, undecoded.
  final JsonMap? loop;

  /// A prompt sent when nothing happens for a while, undecoded.
  final JsonMap? heartbeat;
}

/// A goal the agent pursues over several turns.
final class HermesGoal {
  const HermesGoal({
    required this.title,
    required this.status,
    this.turnsUsed = 0,
    this.maxTurns = 0,
    this.subgoals = const [],
    this.pausedReason,
    this.lastVerdict,
  });

  factory HermesGoal.fromJson(JsonMap json) => HermesGoal(
    title: json.str('title') ?? '',
    status: json.str('status') ?? '',
    turnsUsed: json.integer('turns_used') ?? 0,
    maxTurns: json.integer('max_turns') ?? 0,
    subgoals: json.strings('subgoals'),
    pausedReason: json.text('paused_reason'),
    lastVerdict: json.text('last_verdict'),
  );

  final String title;

  /// `active`, `paused`, `done`, …
  final String status;
  final int turnsUsed;
  final int maxTurns;
  final List<String> subgoals;
  final String? pausedReason;
  final String? lastVerdict;
}

/// The goal, loop or heartbeat of a session changed.
final class SessionControlEvent extends HermesEvent {
  const SessionControlEvent(this.control);

  final HermesSessionControl control;
}

/// What changed in the session list of one profile.
final class ProfileSessionsChange {
  const ProfileSessionsChange({
    required this.profile,
    this.sequence,
    this.sessionIds = const [],
    this.deletedIds = const [],
    this.fullRefresh = false,
  });

  final String profile;
  final int? sequence;
  final List<String> sessionIds;
  final List<String> deletedIds;

  /// The ids do not say everything: read the list again.
  final bool fullRefresh;
}

/// Session lists changed, here or on another client.
final class SessionsChangedEvent extends HermesEvent {
  SessionsChangedEvent._(JsonMap json)
    : profiles = json.strings('profiles'),
      fullRefresh = json.flag('full_refresh'),
      broadcastId = json.text('broadcast_id'),
      changes = [
        for (final item in json.objects('changes'))
          if (item.str('profile') case final String profile)
            ProfileSessionsChange(
              profile: profile,
              sequence: item.integer('seq'),
              sessionIds: item.strings('session_ids'),
              deletedIds: item.strings('deleted_ids'),
              fullRefresh: item.flag('full_refresh'),
            ),
      ];

  final List<String> profiles;
  final List<ProfileSessionsChange> changes;
  final bool fullRefresh;

  /// The same on every connection of one server, to recognise duplicates.
  final String? broadcastId;
}
