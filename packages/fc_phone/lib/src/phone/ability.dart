/// Something agents can use on this phone. One row on the page *What agents can
/// use*.
enum PhoneAbility {
  calendar,
  reminders,
  contacts,
  location,
  health,
  motion,
  photos,
  camera,

  /// Alarms and timers.
  alarms,

  /// Reading and answering the notifications of other apps.
  notifications,

  /// Showing a notification of its own.
  notices,

  /// Preparing texts, e-mails and calls. The user sends them.
  messages,
  clipboard,

  /// Playing sound and pressing the keys of whatever plays.
  media,

  /// Battery, network, storage: nothing personal.
  status,

  /// Which apps there are, and opening them.
  apps,

  /// The shortcuts the user made in the Shortcuts app.
  shortcuts,

  /// Seeing and touching the screen in other apps.
  screen,

  /// Commands in the Linux sandbox.
  shell,
}

enum PermissionState {
  /// The system will ask the user the first time.
  notAsked,
  granted,

  /// A part of it, such as an approximate place or some of the photos.
  limited,

  /// Only the user can change it, in the settings of the system.
  denied,
}

/// Why a switch in the settings of the system is off that stands for a permission
/// nobody can be asked for.
enum SwitchState {
  off,

  /// The switch is grey for an app that does not come from a store, until the
  /// user has allowed "restricted settings" on the page of the app.
  locked,

  /// The phone does not allow it as it is set up now.
  blocked,
}
