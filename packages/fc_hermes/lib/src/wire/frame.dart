import 'package:fc_core/fc_core.dart';

import 'events/event.dart';

/// An event with its place in the stream of its session.
final class HermesFrame {
  const HermesFrame({
    required this.type,
    required this.sessionId,
    required this.event,
    this.sequence,
    this.replayEpoch,
    this.authorityEpoch,
    this.executionGeneration,
    this.admissionId,
    this.isReplayed = false,
  });

  /// Decodes the `params` of an event notification or an item of a replay,
  /// which have the same shape. Null without an event name.
  ///
  /// [sessionIdOf] translates the id on the wire to the one the app uses. They
  /// differ on servers with the older protocol.
  static HermesFrame? decode(
    JsonMap params, {
    bool isReplayed = false,
    String Function(String wireId)? sessionIdOf,
  }) {
    final type = params.str('type');
    if (type == null) return null;
    final wireId = params.str('session_id') ?? '';
    final sessionId = sessionIdOf?.call(wireId) ?? wireId;
    return HermesFrame(
      type: type,
      sessionId: sessionId,
      event: HermesEvent.decode(
        type,
        params.object('payload') ?? const {},
        sessionId: sessionId,
      ),
      sequence: params.integer('seq'),
      replayEpoch: params.text('replay_epoch'),
      authorityEpoch: params.integer('authority_epoch'),
      executionGeneration: params.integer('execution_generation'),
      admissionId: params.text('admission_id'),
      isReplayed: isReplayed,
    );
  }

  final String type;

  /// Empty for events about the whole server.
  final String sessionId;
  final HermesEvent event;

  /// Position within the session. Numbers can be skipped, because the server
  /// joins small pieces of text when it replays them.
  final int? sequence;

  /// Numbering that [sequence] belongs to.
  final String? replayEpoch;
  final int? authorityEpoch;

  /// The turn this belongs to; higher is newer.
  final int? executionGeneration;
  final String? admissionId;

  /// Sent before and repeated after a reconnect.
  final bool isReplayed;
}
