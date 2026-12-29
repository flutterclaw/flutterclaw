import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../proto/proto_writer.dart';
import 'signal_failure.dart';

/// The most messages that may be missing before one.
const int maxSkipped = 2000;

/// A row of keys of which each gives the next one and one for a message.
///
/// Nobody can go back in it. The keys of messages that did not arrive yet are
/// kept in [skipped], by their number.
final class KeyChain {
  KeyChain(this.key, this.index, [Map<int, Uint8List>? skipped])
    : skipped = skipped ?? {};

  Uint8List key;

  /// The number of the next message.
  int index;

  /// Oldest first.
  final Map<int, Uint8List> skipped;

  /// Takes the key of the next message to send.
  Uint8List take() {
    final messageKey = hmacSha256(key, const [1]);
    key = hmacSha256(key, const [2]);
    index++;
    return messageKey;
  }

  /// Finds the key of message [number] without changing anything. Call the second
  /// value when the message was right. Throws a [SignalFailure].
  (Uint8List, void Function()) peek(int number) {
    if (number < index) {
      final messageKey = skipped[number];
      if (messageKey == null) {
        throw const SignalFailure(SignalTrouble.duplicate);
      }
      return (messageKey, () => skipped.remove(number));
    }
    if (number - index > maxSkipped) {
      throw const SignalFailure(SignalTrouble.tooFarAhead);
    }
    final ahead = KeyChain(key, index);
    while (ahead.index < number) {
      final at = ahead.index;
      ahead.skipped[at] = ahead.take();
    }
    final messageKey = ahead.take();
    return (
      messageKey,
      () {
        key = ahead.key;
        index = ahead.index;
        skipped.addAll(ahead.skipped);
        dropOldest(skipped.length - maxSkipped);
      },
    );
  }

  /// Forgets the keys of [count] missing messages.
  void dropOldest(int count) {
    if (count <= 0) return;
    skipped.keys.take(count).toList().forEach(skipped.remove);
  }

  /// Writes [skipped] into two fields, of which [field] is the first.
  void writeSkipped(ProtoWriter writer, int field) {
    skipped.forEach((number, messageKey) {
      writer
        ..integer(field, number)
        ..bytes(field + 1, messageKey);
    });
  }
}

/// Keeps the keys of at most [maxSkipped] missing messages in all [chains]
/// together, which come with the oldest first. Somebody who never sends what is
/// missing must not fill the database.
void limitSkipped(Iterable<KeyChain> chains) {
  var tooMany =
      chains.fold(0, (sum, chain) => sum + chain.skipped.length) - maxSkipped;
  for (final chain in chains) {
    if (tooMany <= 0) return;
    final before = chain.skipped.length;
    chain.dropOldest(tooMany);
    tooMany -= before - chain.skipped.length;
  }
}
