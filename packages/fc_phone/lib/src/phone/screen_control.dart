import 'package:meta/meta.dart';

import 'pictures.dart';

/// Seeing and touching the screen in other apps. Only on Android, and only in
/// the edition of the app that is not from Google Play.
abstract interface class ScreenControl {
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

  Future<ScreenView> look({int maxElements = 200, bool withPicture = false});

  // Whatever touches or types fails when another app or a dialog of the system
  // is in front than in the last look: it could be the one for a permission.

  /// [element] is the id of a [ScreenElement] of the last [look].
  Future<void> tapElement(int element, {bool isLong = false});

  Future<void> tap(int x, int y, {bool isLong = false});

  Future<void> swipe({
    required int fromX,
    required int fromY,
    required int toX,
    required int toY,
    Duration duration = const Duration(milliseconds: 300),
  });

  Future<void> type(int element, String text);

  Future<void> press(ScreenKey key);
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

enum ScreenKey { back, home, recents, notifications, quickSettings, enter }

@immutable
final class ScreenView {
  const ScreenView({
    required this.appId,
    required this.app,
    required this.width,
    required this.height,
    required this.elements,
    this.wasCut = false,
    this.picture,
  });

  final String appId;
  final String app;
  final int width;
  final int height;

  /// In reading order.
  final List<ScreenElement> elements;

  /// There were more than asked for.
  final bool wasCut;

  /// Null where the app forbids it.
  final PhoneFile? picture;
}

@immutable
final class ScreenElement {
  const ScreenElement({
    required this.id,
    required this.kind,
    required this.x,
    required this.y,
    this.text,
    this.description,
    this.isEditable = false,
    this.isClickable = false,
    this.isChecked,
    this.isPassword = false,
  });

  final int id;

  /// Such as `button` or `text field`.
  final String kind;

  /// Its middle.
  final int x;
  final int y;

  /// What is written on it or in it.
  final String? text;

  /// What it is called where that is not written on it, such as the hint or the
  /// label of a field.
  final String? description;
  final bool isEditable;
  final bool isClickable;

  /// Null for what cannot be checked.
  final bool? isChecked;
  final bool isPassword;
}
