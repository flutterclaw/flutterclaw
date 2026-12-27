import 'package:meta/meta.dart';

/// Why something did not work. The app has words and one remedy for each.
enum TroubleKind {
  /// This phone has no network.
  offline,

  /// Nobody answers at that address.
  unreachable,

  /// The name in the address does not exist.
  unknownHost,

  /// The machine is there, but the program is not running.
  refused,

  /// An answer took too long.
  timeout,

  /// The certificate is not trusted, has expired or is for another name.
  certificate,

  /// Something answers, but it is neither Hermes nor OpenClaw.
  notAGateway,

  /// It is one of them, at the port of another service. `Trouble.suggestion` has
  /// the likely address.
  wrongPort,

  /// The machine does not accept this address or this app. Its owner has to
  /// change a setting there.
  notAllowed,

  /// Nobody is signed in yet.
  signInNeeded,

  /// The sign-in has expired or was ended on the machine.
  signedOut,

  /// Somebody has to accept this phone on the machine.
  /// `Trouble.requestId` names the request.
  waitingForApproval,

  /// This phone was turned away.
  rejected,

  /// The program on the machine is too old for this app.
  machineTooOld,

  /// This app is too old for the program on the machine.
  appTooOld,

  /// It is starting, restarting or being updated.
  notReady,

  /// Too many requests or connections.
  busy,

  /// It does not have what was asked for, such as a deleted chat.
  notFound,

  /// Something changed in the meantime. Looking again helps.
  changed,

  /// This machine cannot do that.
  unsupported,

  /// The file or the message is too large.
  tooLarge,

  /// The machine refused, for a reason of its own.
  refusedByMachine,

  /// Its answer made no sense, or something broke.
  broken,
}

/// Why something did not work, without any secret in it.
@immutable
final class Trouble implements Exception {
  const Trouble(
    this.kind, {
    this.detail,
    this.suggestion,
    this.requestId,
    this.retryAfter,
  });

  final TroubleKind kind;

  /// For the technically minded, in English: an error code or what the machine
  /// said.
  final String? detail;

  /// An address that would probably work.
  final String? suggestion;

  /// What to look for on the machine.
  final String? requestId;

  /// As the machine wishes.
  final Duration? retryAfter;

  @override
  bool operator ==(Object other) =>
      other is Trouble &&
      other.kind == kind &&
      other.detail == detail &&
      other.suggestion == suggestion &&
      other.requestId == requestId &&
      other.retryAfter == retryAfter;

  @override
  int get hashCode =>
      Object.hash(kind, detail, suggestion, requestId, retryAfter);

  @override
  String toString() =>
      detail == null ? 'Trouble: ${kind.name}' : '${kind.name}: $detail';
}
