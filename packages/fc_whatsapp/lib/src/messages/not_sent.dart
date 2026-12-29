import 'dart:async';

import '../api/closed.dart';
import '../api/messages.dart';
import '../connection/queries.dart';

/// Why a message did not leave, when something went wrong before it did. Null for
/// what is no answer of the network, such as a mistake of ours.
WaNotSent? notSentBecause(Object error) => switch (error) {
  final WaNotSent known => known,
  WaClosed() || TimeoutException() => const WaNotSent(WaRefusal.offline),
  WaRefused(:final code) => refusedWith(code),
  _ => null,
};

/// What the number means with which the server refused a message or a question
/// about it.
WaNotSent refusedWith(int code) => WaNotSent(switch (code) {
  404 || 406 || 410 => WaRefusal.noRecipient,
  // The account may not write to strangers now, and there is no token.
  463 => WaRefusal.notAllowed,
  429 => WaRefusal.tooMany,
  _ => WaRefusal.refused,
}, code: code);
