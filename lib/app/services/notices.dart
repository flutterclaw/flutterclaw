import 'package:fc_client/fc_client.dart' show Live;

export 'package:fc_client/fc_client.dart' show Live;

/// What the app tells the user while it is not on the screen.
abstract interface class Notices {
  Live<NoticePermission> get permission;

  /// Asks for the permission, once; later the system does not show the question
  /// any more.
  Future<NoticePermission> ask();

  /// Whether the user has switched off [topic] in the settings of the system.
  Future<bool> isOff(NoticeSubject topic);
  void openSystemSettings();

  /// Whether the system lets the app show work above other apps. Null where no
  /// app can.
  Future<bool?> mayShowAbove();

  /// Where the user allows it.
  void openAboveSettings();
}

enum NoticePermission { notAsked, granted, denied }

/// What a notice is about. Android has a switch for each of them in its settings.
enum NoticeSubject {
  /// An agent waits for an answer.
  needsYou,

  /// An agent has finished while the user was away.
  replies,

  /// The result of a routine.
  routines,

  /// Something does not work: a machine is signed out, a routine failed.
  problems,
}
