// The door of the app: asks the owner of the phone. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/lock.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Lock.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Lock.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
/// How the phone recognizes its owner. The code of the screen lock works besides
/// [face], [touch], [optic] and [other], too.
enum NativeLockKind {
  /// The phone opens for everybody.
  none,

  /// A code, a pattern or a password, and nothing else that is set up.
  code,

  /// Face ID. Android does not tell which of several ways is set up, and then says
  /// [other].
  face,
  touch,
  optic,
  other,
}

enum NativeUnlock {
  /// It is the owner.
  yes,

  /// Not recognized, or tried too often.
  refused,

  /// The user or the system closed the question.
  cancelled,

  /// The phone has no screen lock any more, so nobody can be recognized.
  noLock,
}

/// The time since the app was last on the screen.
class NativeAbsence {
  NativeAbsence({required this.millis, required this.isErrand});

  /// Since the app left the screen, until now. Counts while the phone sleeps, and a
  /// clock that somebody sets does not change it.
  int millis;

  /// A window that the app opened itself covered it, such as the camera, a picker or
  /// the browser. On iOS those are pages inside of the app, and this says that one of
  /// them was open when the user left.
  bool isErrand;
}

/// What lies over the window while the app is away. Colors are ARGB.
class NativeCover {
  NativeCover({required this.color, required this.symbolColor});

  int color;

  /// Of the lock in the middle. Android draws none.
  int symbolColor;
}

@HostApi()
abstract class LockHostApi {
  NativeLockKind kind();

  /// Asks with a window of the system. [reason] says what for. Fails with
  /// `background` while the app is not on the screen.
  @async
  NativeUnlock unlock(String title, String reason);

  /// Null when the app has not left the screen since its process began.
  NativeAbsence? absence();

  /// From now on [cover] is laid over the window whenever the app leaves the screen,
  /// and stays there until [reveal]: what was drawn before must not be seen again
  /// before Dart has decided. It also keeps the window out of the list of recent
  /// apps; before Android 13 that blocks screenshots, too. Null ends all of this.
  void setCover(NativeCover? cover);

  /// Takes the cover away. Ignored while the app is not on the screen.
  void reveal();
}
