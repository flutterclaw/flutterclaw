// The pill above other apps that shows what an agent does. Only on Android.
// Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/pill.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Pill.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
enum PillPhase { working, needsYou, done, failed }

class WorkPill {
  WorkPill({
    required this.id,
    required this.agent,
    required this.orbColors,
    required this.attention,
    required this.step,
    required this.earlier,
    required this.phase,
    required this.payload,
    required this.hideLabel,
    required this.moveLabel,
  });

  /// Of the work, the same until it ends.
  String id;

  /// Only spoken, because the orb says it to the eye.
  String agent;
  List<int> orbColors;

  /// The color of the ring around the orb while the agent waits for the user.
  int attention;
  String step;

  /// What the agent did before, the last first.
  List<String> earlier;
  PillPhase phase;

  /// Comes back with a tap, the way a notification does it.
  String payload;

  /// For a screen reader, in the place of a swipe and of dragging it.
  String hideLabel;
  String moveLabel;
}

/// Shows one piece of work at the edge of the screen while the user is in
/// another app. It is not there above the lock screen, above our own app, and
/// while an agent operates the phone, which has a bar of its own.
///
/// It needs the accessibility service or the permission to draw above others.
@HostApi()
abstract class PillHostApi {
  Stream<PillEvent> events();

  /// Whether the system lets us show it at all.
  bool isAllowed();

  /// Shows [pill] in the place of the one before. After [end] it waits until
  /// that one is gone. False when it is not allowed.
  bool show(WorkPill pill);

  /// Shows for a moment how it ended. Does nothing when another one is shown.
  void end(WorkPill pill);

  /// Takes everything away at once.
  void hide();
}

sealed class PillEvent {}

/// The user swiped it away. It does not come back under this id.
class PillHidden extends PillEvent {
  PillHidden(this.id);

  String id;
}
