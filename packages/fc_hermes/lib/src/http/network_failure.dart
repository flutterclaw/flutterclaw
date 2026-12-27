import 'dart:async';
import 'dart:io';

import '../connection/failure.dart';

/// Turns what `dart:io` throws while it connects into something the user can
/// act on. Rethrows what is not about the network.
Never throwNetworkFailure(Object error, StackTrace stack) {
  final failure = networkFailureOf(error);
  if (failure == null) Error.throwWithStackTrace(error, stack);
  Error.throwWithStackTrace(failure, stack);
}

HermesFailure? networkFailureOf(Object error) => switch (error) {
  final HermesFailure failure => failure,
  // The connection broke during the handshake: nothing is wrong with the
  // certificate, and trying again can help.
  HandshakeException(osError: null, :final message) => HermesFailure(
    HermesFailureKind.unreachable,
    detail: message,
  ),
  TlsException(:final message, :final osError) => HermesFailure(
    HermesFailureKind.tls,
    detail: osError?.message ?? message,
  ),
  SocketException(:final osError, :final message) => HermesFailure(
    _isLookup(error) ? HermesFailureKind.unknownHost : _kindOf(error),
    detail: osError?.message ?? message,
  ),
  TimeoutException() => const HermesFailure(
    HermesFailureKind.unreachable,
    detail: 'No answer in time',
  ),
  HttpException(:final message) => HermesFailure(
    HermesFailureKind.unreachable,
    detail: message,
  ),
  _ => null,
};

bool _isLookup(SocketException error) =>
    error.message.contains('Failed host lookup');

/// Without any route the phone itself is offline, whatever the system says.
/// Having no IPv6 is normal, though, and says nothing about the phone.
HermesFailureKind _kindOf(SocketException error) =>
    switch (error.osError?.errorCode) {
      // ENETUNREACH on Linux and Android, and on Darwin.
      101 || 51 when error.address?.type != InternetAddressType.IPv6 =>
        HermesFailureKind.offline,
      _ => HermesFailureKind.unreachable,
    };
