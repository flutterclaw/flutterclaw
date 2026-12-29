import 'package:flutter/services.dart';

/// Why the phone refused something.
enum NativeErrorCode {
  /// Something went wrong that the caller cannot do anything about.
  failed,

  /// The user did not allow it, or did not allow enough.
  permission,

  /// This phone, this version of the system or this build cannot do it.
  unsupported,

  /// What it is about does not exist any more.
  notFound,

  /// Only possible while the app is on screen.
  background,

  /// The user has not switched the access on in the system settings.
  off,

  /// Somebody called it off.
  cancelled,

  /// Something has to be installed first.
  missing,

  /// The storage of the phone is full, or nearly.
  noSpace,

  /// It is larger than what the app takes.
  tooLarge,

  /// The phone is locked.
  locked,

  /// An app or a page that agents never see or touch.
  protected,

  /// The user stopped the agent.
  stopped,

  /// The user has the phone in their hands, and the agent has to wait.
  paused,
}

/// A refusal of the phone. [message] is for the log, not for the user.
final class NativeException implements Exception {
  const NativeException(this.code, this.message);

  const NativeException.unsupported([
    this.message = 'Not available on this platform',
  ]) : code = NativeErrorCode.unsupported;

  final NativeErrorCode code;
  final String message;

  static NativeException of(PlatformException error) =>
      NativeException(switch (error.code) {
        // The native half is not there, as in a test or on a desktop.
        'channel-error' => NativeErrorCode.unsupported,
        final name =>
          NativeErrorCode.values.asNameMap()[name] ?? NativeErrorCode.failed,
      }, error.message ?? error.code);

  @override
  String toString() => 'NativeException.${code.name}: $message';
}

/// Runs [call] and throws a [NativeException] instead of the error of the
/// platform channel. [absent] is the answer where the native half is not there
/// at all, as on a desktop and in tests; without it that is a failure too.
Future<T> calling<T>(Future<T> Function() call, {T Function()? absent}) async {
  try {
    return await call();
  } on PlatformException catch (error, stack) {
    if (absent != null && isAbsent(error)) return absent();
    Error.throwWithStackTrace(NativeException.of(error), stack);
  }
}

/// Like [calling], for wishes that a platform may ignore.
Future<void> wishing(Future<void> Function() call) =>
    calling(call, absent: () {});

bool isAbsent(Object error) =>
    error is PlatformException && error.code == 'channel-error';
