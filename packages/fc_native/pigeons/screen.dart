// Operating other apps with the accessibility service. Only on Android,
// where the app module implements it. Generate with tool/gen_pigeon.sh.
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
    required this.parent,
    required this.window,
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

  /// The nearest element of the snapshot around it.
  int? parent;

  /// Counts the windows from the top.
  int window;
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
    required this.isAllowed,
    required this.windowId,
    required this.isDialog,
    required this.isKeyboardOpen,
    required this.width,
    required this.height,
    required this.elements,
    required this.windowApps,
    required this.wasTruncated,
    this.care,
  });

  /// The app in front. Pages of the system that only the user decides about have
  /// a name of their own, which begins with that of their app and a `#`.
  String packageName;
  String appName;

  /// Why the user has to decide about it by name, or null.
  ScreenCare? care;

  /// Whether the user allowed it. Otherwise there are no elements.
  bool isAllowed;

  /// The window in front. Another page of an app is mostly another one.
  int windowId;

  /// The window in front covers only a part of the screen.
  bool isDialog;
  bool isKeyboardOpen;
  int width;
  int height;

  /// Of all windows of allowed apps that the user can reach, from top to bottom.
  List<ScreenElement> elements;

  /// Whose these windows are, in the same order.
  List<ScreenWindowApp> windowApps;
  bool wasTruncated;
}

class ScreenWindowApp {
  ScreenWindowApp({required this.packageName, required this.name, this.care});

  String packageName;
  String name;
  ScreenCare? care;
}

/// What an app does that its user has to know before an agent may use it.
enum ScreenCare {
  /// It decides what apps may do, or how the phone is protected.
  rights,

  /// It installs and removes apps.
  installs,

  /// It holds passwords or codes.
  secrets,

  /// It pays or holds money.
  money,

  /// It runs commands on the phone.
  commands,
}

/// The way of a finger over the screen.
class ScreenFinger {
  ScreenFinger({
    required this.fromX,
    required this.fromY,
    required this.toX,
    required this.toY,
    required this.startMillis,
    required this.holdMillis,
    required this.millis,
  });

  int fromX;
  int fromY;
  int toX;
  int toY;

  /// When it comes down.
  int startMillis;

  /// How long it rests before it moves, which picks things up. Only for one
  /// finger alone.
  int holdMillis;

  /// How long it moves, or stays where it is.
  int millis;
}

/// A box with a number on a picture.
class ScreenMark {
  ScreenMark({
    required this.number,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  int number;
  int left;
  int top;
  int right;
  int bottom;
}

class ScreenShot {
  ScreenShot({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.isSame,
  });

  Uint8List jpeg;
  int width;
  int height;

  /// Whether it looks like the picture before it, without the marks.
  bool isSame;
}

enum ScreenDirection { up, down, left, right }

enum ScreenScroll {
  moved,

  /// There is nothing more in this direction.
  atEnd,

  /// The app does not offer it, so that only a finger can try.
  impossible,
}

enum ScreenKey {
  back,
  home,
  recents,
  notifications,
  quickSettings,
  enter,
  hideKeyboard,

  // Keys of a keyboard, for the field that is selected. From Android 13 on.
  delete,
  tab,
  up,
  down,
  left,
  right,
}

class ScreenApp {
  ScreenApp({
    required this.packageName,
    required this.name,
    required this.isProtected,
    required this.isBrowser,
    required this.isMessenger,
    required this.isSystem,
    required this.hasIcon,
    this.care,
  });

  String packageName;
  String name;

  /// No agent may use it: it is this app, or the lock.
  bool isProtected;

  /// Why the user has to decide about it by name, or null.
  ScreenCare? care;

  /// It opens every page of the web.
  bool isBrowser;

  /// It opens the links of a messenger in which agents answer.
  bool isMessenger;

  /// It came with the phone.
  bool isSystem;

  /// The user can open it. Without this it only works for other apps.
  bool hasIcon;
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
    this.reply,
  });

  String id;
  String title;
  String text;
  List<ScreenQuestionButton> buttons;

  /// A field for an answer in the words of the user. Without it nothing can be
  /// written.
  ScreenReply? reply;
}

class ScreenReply {
  ScreenReply({
    required this.id,
    required this.hint,
    required this.send,
    required this.draft,
  });

  /// Comes back as the button that was pressed.
  String id;

  /// Says what the field is for while it is empty.
  String hint;
  String send;

  /// What stands in it already, because it did not arrive the first time.
  String draft;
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
/// [apps], [opensFromAnywhere], [openAddress] and [openApp] without the bar need no access.
///
/// Every action fails with `locked` while the phone is locked, with `protected`
/// on what we never touch (this app, pages where its rights are, the lock of the
/// phone, our own questions), and with `stopped` after the user pressed Stop.
/// While the user has the phone or is asked something, it fails with `paused`. A
/// touch that the user interrupted fails with it too, and may have arrived.
@HostApi()
abstract class ScreenHostApi {
  Stream<ScreenEvent> events();

  ScreenAccess access();

  void openAccessSettings();

  /// The apps the user allowed, instead of those before. Nothing of others is
  /// read, touched or on a picture. Forgotten when the bar goes.
  void allowApps(List<String> packageNames);

  /// With [isSettled] it waits until the screen has stood still for a moment
  /// after the last action, for one and a half seconds at most.
  @async
  ScreenSnapshot snapshot(int maxElements, bool isSettled);

  /// Waits until something has changed since the last snapshot began. False
  /// when nothing did in time.
  @async
  bool awaitChange(int mostMillis);

  /// A JPEG whose longer side has at most [maxSide] pixels.
  @async
  ScreenShot screenshot(int maxSide, int quality, List<ScreenMark> marks);

  /// The element is looked for again when the app has moved it. Fails with
  /// `notFound` when it says something else by now.
  @async
  void tapElement(int id, bool isLong, String expectedPackage);

  @async
  void touch(List<ScreenFinger> fingers, String expectedPackage);

  /// Writes into a field, in the ways the app may understand one after the
  /// other. [isAdded] keeps what is there. Returns whether the field shows it.
  /// A field for a password takes only text that [isSecret], and never shows it.
  @async
  bool setText(
    int id,
    String text,
    bool isAdded,
    bool isSecret,
    String expectedPackage,
  );

  /// Scrolls the list that [id] is in, or the largest one.
  @async
  ScreenScroll scroll(
    int? id,
    ScreenDirection direction,
    String expectedPackage,
  );

  /// Null is fine for [expectedPackage] with the keys that lead away from any
  /// app.
  @async
  void press(ScreenKey key, String? expectedPackage);

  /// While the bar is shown, it completes when the app is on the screen.
  /// Otherwise it fails with `background` when this app is not there and
  /// [opensFromAnywhere] is false.
  @async
  void openApp(String packageName);

  /// Opens [link] in an allowed app and in no other. Fails with `notFound` when
  /// the app does not open such links.
  @async
  void openLink(String packageName, String link);

  /// Those with an icon, or really all of them.
  @async
  List<ScreenApp> apps(bool isAll);

  /// Whether an app or an address opens while another app is in front: Android
  /// lets those do it that may operate other apps or show themselves above them.
  bool opensFromAnywhere();

  /// In the app made for it, under the same conditions as [openApp]. Fails with
  /// `notFound` when there is none.
  @async
  void openAddress(String address);

  /// Fails with `locked` when [showControlBar] would, and changes nothing.
  void checkUnlocked(bool mayWake);

  /// Shows who controls the phone and a stop button above every app. Actions
  /// are refused while it is not visible. The screen stays on until it goes.
  ///
  /// With [mayWake] a phone that sleeps is woken first, if its lock is only a
  /// swipe. One that wants a code or a finger stays locked.
  @async
  void showControlBar(
    String agentName,
    String step,
    ScreenBarLabels labels,
    bool mayWake,
  );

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
  ScreenQuestionAnswered(this.id, this.button, this.text);

  String id;
  String button;

  /// What the user wrote in the field, when they sent that.
  String? text;
}
