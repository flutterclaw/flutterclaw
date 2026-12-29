import 'package:meta/meta.dart';

import 'screen_view.dart';

export 'screen_view.dart';

/// Seeing and touching the screen in other apps. Only on Android.
abstract interface class ScreenControl {
  /// Throws when the phone is locked and [begin] could not change that, so that
  /// nobody is asked for something that cannot begin. Changes nothing.
  Future<void> checkUnlocked();

  /// Shows on top of everything that [agent] controls the phone, with a way to
  /// stop it. Nothing else works before.
  ///
  /// [onStopped] is called once when it ends without [end].
  ///
  /// The screen stays on until then.
  Future<void> begin({
    required String agent,
    required void Function(ScreenStop why) onStopped,
  });

  /// Waits as long as the user has the phone: after they touched the screen or
  /// while they are asked something, until they give it back. Everything below
  /// throws [ScreenPaused] meanwhile.
  ///
  /// Returns whether they have used it since the last call of this, so that the
  /// screen can show something else than what the agent knows.
  Future<bool> awaitTurn();

  /// Whether the user is being asked something. The agent rests, and the sign on
  /// the screen says so.
  Future<void> waitForUser({required bool isWaiting});

  /// What the agent is about to do, in a few words.
  Future<void> show(String step);

  Future<void> end();

  /// The apps the user allowed, instead of those before. Of any other only the
  /// name is told, and nothing in it is touched.
  Future<void> allow(Set<String> appIds);

  /// With [isSettled] once everything stands still that the last touch set in
  /// motion, or after a moment when it does not.
  Future<ScreenView> look({int maxElements = 400, bool isSettled = false});

  /// Waits for [most] until something has changed since the last [look].
  Future<bool> awaitChange(Duration most);

  /// Null where the app allows none.
  Future<ScreenShot?> picture({List<ScreenMark> marks = const []});

  // Whatever touches or types fails when another app or a dialog of the system
  // is in front than in the last look: it could be the one for a permission.

  /// [element] is the id of a [ScreenElement] of the last [look].
  Future<void> tapElement(int element, {bool isLong = false});

  Future<void> touch(List<ScreenFinger> fingers);

  /// Writes [text] instead of what is in the field, or with [isAdded] after it.
  /// Returns whether the field shows it. A field for a password takes only text
  /// that [isSecret], and never shows it.
  Future<bool> type(
    int element,
    String text, {
    bool isAdded = false,
    bool isSecret = false,
  });

  /// Scrolls the list [element] is in, or the largest one.
  Future<ScreenScroll> scroll(ScreenDirection direction, {int? element});

  Future<void> press(ScreenKey key);

  /// Opens [link] in the app [appId], which must be one the user allowed.
  Future<void> openLink(String appId, Uri link);
}

/// Why the control of the screen ended.
enum ScreenStop {
  /// The user pressed the button for it.
  user,

  /// The screen went off or the phone was locked.
  lock,

  /// The access was switched off, or the phone cannot go on.
  access,
}

/// The user has the phone in their hands. Of a touch that this ended, nobody
/// knows whether it arrived; anything else was not done.
@immutable
final class ScreenPaused implements Exception {
  const ScreenPaused();

  @override
  String toString() => 'The user is using the phone.';
}

enum ScreenDirection { up, down, left, right }

enum ScreenScroll {
  moved,
  atEnd,

  /// The app does not offer it. A finger can try.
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
  delete,
  tab,
  up,
  down,
  left,
  right,
}
