// Operating other apps with the accessibility service. Only in the `full` build for
// Android, whose app module implements it. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/screen.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Screen.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
enum ScreenAccess {
  /// This build cannot do it.
  unsupported,
  off,

  /// The system asks for an extra step for apps that do not come from a store.
  restricted,

  /// Advanced Protection does not allow it.
  blocked,
  on,
}

class ScreenElement {
  ScreenElement({
    required this.id,
    required this.role,
    required this.text,
    required this.hint,
    required this.resourceName,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.depth,
    required this.isClickable,
    required this.isEditable,
    required this.isScrollable,
    required this.isChecked,
    required this.isFocused,
    required this.isEnabled,
    required this.isPassword,
  });

  /// Valid until the next snapshot.
  int id;
  String role;

  /// Never the content of a password field.
  String? text;
  String? hint;
  String? resourceName;
  int left;
  int top;
  int right;
  int bottom;
  int depth;
  bool isClickable;
  bool isEditable;
  bool isScrollable;
  bool? isChecked;
  bool isFocused;
  bool isEnabled;
  bool isPassword;
}

class ScreenSnapshot {
  ScreenSnapshot({
    required this.packageName,
    required this.appName,
    required this.width,
    required this.height,
    required this.elements,
    required this.wasTruncated,
  });

  String packageName;
  String appName;
  int width;
  int height;
  List<ScreenElement> elements;
  bool wasTruncated;
}

enum ScreenKey { back, home, recents, notifications, quickSettings, enter }

class ScreenApp {
  ScreenApp({
    required this.packageName,
    required this.name,
    required this.isProtected,
    required this.isBrowser,
    required this.isMessenger,
  });

  String packageName;
  String name;

  /// No agent may use it.
  bool isProtected;

  /// It opens every page of the web.
  bool isBrowser;

  /// It opens the links of a messenger in which agents answer.
  bool isMessenger;
}

/// What the bar says, in the language of the user.
class ScreenBarLabels {
  ScreenBarLabels({
    required this.stop,
    required this.goOn,
    required this.paused,
    required this.asking,
  });

  String stop;

  /// On the button that gives the phone back to the agent.
  String goOn;

  /// While the user has the phone.
  String paused;

  /// While the agent waits for an answer of the user.
  String asking;
}

class ScreenQuestion {
  ScreenQuestion({
    required this.id,
    required this.title,
    required this.text,
    required this.buttons,
  });

  String id;
  String title;
  String text;
  List<ScreenQuestionButton> buttons;
}

class ScreenQuestionButton {
  ScreenQuestionButton({
    required this.id,
    required this.label,
    required this.opensApp,
  });

  String id;
  String label;

  /// Leads to this app, where the rest can be seen and answered.
  bool opensApp;
}

/// `expectedPackage` is the app that the agent has looked at. Nothing is touched, and
/// the call fails with `notFound`, when another one is in front by now, such as a
/// question for a permission.
///
/// Every action fails with `locked` while the phone is locked, with `protected`
/// on screens we never touch (password managers, payment, system permission
/// dialogs, our own approvals), and with `stopped` after the user pressed Stop.
/// While the user has the phone or is asked something, it fails with `paused`. A
/// touch that the user interrupted fails with it too, and may have arrived.
@HostApi()
abstract class ScreenHostApi {
  Stream<ScreenEvent> events();

  ScreenAccess access();

  void openAccessSettings();

  @async
  ScreenSnapshot snapshot(int maxElements);

  /// A JPEG whose longer side has at most [maxSide] pixels.
  @async
  Uint8List screenshot(int maxSide, int quality);

  @async
  void tapElement(int id, String expectedPackage);

  @async
  void tap(int x, int y, int holdMillis, String expectedPackage);

  @async
  void swipe(
    int fromX,
    int fromY,
    int toX,
    int toY,
    int millis,
    String expectedPackage,
  );

  @async
  void setText(int id, String text, String expectedPackage);

  /// Only `enter` needs [expectedPackage]. The others lead away from any app.
  @async
  void press(ScreenKey key, String? expectedPackage);

  /// While the bar is shown, it completes when the app is on the screen.
  /// Otherwise this app has to be there, or it fails with `background`.
  @async
  void openApp(String packageName);

  @async
  List<ScreenApp> apps();

  /// Shows who controls the phone and a stop button above every app. Actions
  /// are refused while it is not visible. The screen stays on until it goes.
  @async
  void showControlBar(String agentName, String step, ScreenBarLabels labels);

  void updateControlBar(String step);

  void hideControlBar();

  /// Waits while the user has the phone or is asked something. Returns whether
  /// they have used it since the last call.
  @async
  bool awaitTurn();

  /// Whether the user is asked something, here or anywhere else.
  void waitForUser(bool isWaiting);

  /// Asks on the bar. Only the user can press its buttons: agents neither see
  /// nor touch it, and nothing else on the screen while it is there.
  @async
  void showQuestion(ScreenQuestion question);

  void hideQuestion(String id);
}

sealed class ScreenEvent {}

class ScreenAccessChanged extends ScreenEvent {
  ScreenAccessChanged(this.access);

  ScreenAccess access;
}

/// The user pressed Stop, or the screen went off.
class ScreenControlEnded extends ScreenEvent {
  ScreenControlEnded(this.reason);

  /// `stop` or `lock`.
  String reason;
}

/// The user pressed a button of a question on the bar, which is gone then.
class ScreenQuestionAnswered extends ScreenEvent {
  ScreenQuestionAnswered(this.id, this.button);

  String id;
  String button;
}
