import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import 'chain.dart';
import 'session_state.dart';
import 'signal_failure.dart';
import 'signal_messages.dart';

/// All sessions with one device.
///
/// The first is the one to write with. The others are older, or began at the
/// same time as the first, and only serve for messages that are still on their
/// way.
final class SessionRecord {
  SessionRecord([List<SessionState>? states]) : _states = states ?? [];

  factory SessionRecord.read(Uint8List bytes) {
    final reader = ProtoReader(bytes);
    final states = <SessionState>[];
    while (reader.moveNext()) {
      if (reader.field == 1) states.add(SessionState.read(reader.message()));
    }
    return SessionRecord(states);
  }

  /// How many sessions are kept besides the present one.
  static const maxArchived = 40;

  final List<SessionState> _states;

  SessionState? get current => _states.firstOrNull;

  int get length => _states.length;

  /// Makes [state] the present session. Those with another identity than its go,
  /// because the other side has new keys and cannot write with them any more.
  void begin(SessionState state) {
    _states
      ..removeWhere(
        (old) => !constantTimeEquals(old.remoteIdentity, state.remoteIdentity),
      )
      ..insert(0, state);
  }

  /// Takes over the sessions of [other], which come after those that are here.
  void append(SessionRecord other) {
    final identity = current?.remoteIdentity;
    for (final state in other._states) {
      if (identity == null ||
          constantTimeEquals(identity, state.remoteIdentity)) {
        _states.add(state);
      }
    }
  }

  /// The session that the other side began with [baseKey].
  SessionState? withBaseKey(Uint8List baseKey) => _states
      .where((state) => constantTimeEquals(state.baseKey, baseKey))
      .firstOrNull;

  /// Decrypts with the session to which [message] belongs, which becomes the
  /// present one. Throws a [SignalFailure].
  Uint8List decrypt(SignalMessage message, Uint8List localIdentity) {
    if (_states.isEmpty) throw const SignalFailure(SignalTrouble.noSession);
    final known = _states.where((state) => state.knows(message.ratchetKey));
    var failure = const SignalFailure(SignalTrouble.damaged);
    // A new ratchet key can belong to any of them.
    for (final state in known.isEmpty ? [..._states] : known.toList()) {
      try {
        final plaintext = state.decrypt(message, localIdentity);
        _states
          ..remove(state)
          ..insert(0, state);
        return plaintext;
      } on SignalFailure catch (error) {
        if (error.trouble != SignalTrouble.damaged) failure = error;
      }
    }
    throw failure;
  }

  Uint8List toBytes() {
    if (_states.length > maxArchived + 1) {
      _states.removeRange(maxArchived + 1, _states.length);
    }
    limitSkipped([
      for (final state in _states.reversed) ...state.receivingChains,
    ]);
    final writer = ProtoWriter();
    for (final state in _states) {
      final fields = ProtoWriter();
      state.write(fields);
      writer.bytes(1, fields.toBytes());
    }
    return writer.toBytes();
  }
}
