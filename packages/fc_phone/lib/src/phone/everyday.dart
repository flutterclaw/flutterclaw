import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'app_pages.dart';

import 'pictures.dart';

/// Notifications of other apps.
abstract interface class PostedNotices {
  /// What is in the notification shade now, the newest first.
  Future<List<PostedNotice>> list();

  Future<void> open(String key);

  Future<void> dismiss(String key);

  Future<void> reply(String key, String text);
}

@immutable
final class PostedNotice {
  const PostedNotice({
    required this.key,
    required this.app,
    required this.postedAt,
    this.packageName,
    this.title,
    this.text,
    this.canReply = false,
    this.canDismiss = true,
  });

  final String key;

  /// Its name, as the user knows it.
  final String app;
  final String? packageName;
  final DateTime postedAt;
  final String? title;
  final String? text;
  final bool canReply;
  final bool canDismiss;
}

/// Texts, e-mails and calls. The app of the phone opens with everything filled
/// in, and the user sends it or not.
abstract interface class Messages {
  Future<void> writeText(List<String> recipients, String text);

  Future<void> writeEmail({
    required List<String> to,
    String subject = '',
    String body = '',
  });

  Future<void> call(String number);
}

abstract interface class Clipboard {
  /// Null when it is empty or holds no text.
  Future<String?> read();

  Future<void> write(String text);
}

/// Sound.
abstract interface class Player {
  /// Plays a file or an address of the web and returns when it has begun.
  Future<void> play(Uri source, {String? title, String? artist});

  /// Speaks [text] and returns when it has ended.
  Future<void> speak(String text, {String? language, CancelToken? cancel});

  /// Presses the key for whatever app is playing.
  Future<void> press(MediaKey key);

  /// Goes to [place] from the start of what was given to [play]. Fails when
  /// that is over: the sound of other apps cannot be moved.
  Future<void> seek(Duration place);

  /// What was given to [play] and is not over yet, or null. No app sees what
  /// others play.
  Future<SoundNow?> now();

  /// The volume of the phone, between 0 and 1. Null where an app cannot tell or
  /// change it.
  Future<double?> volume([double? value]);

  /// The volume of what is given to [play], also of what comes later, between 0
  /// and 1. The volume of the phone stays as it is.
  Future<double> ownVolume([double? value]);
}

/// Where the sound is that the app plays.
@immutable
final class SoundNow {
  const SoundNow({
    required this.isPlaying,
    this.isLoading = false,
    this.title,
    this.place = Duration.zero,
    this.length,
  });

  /// False while it is paused.
  final bool isPlaying;

  /// Whether it has not begun, as its address has not answered yet.
  final bool isLoading;
  final String? title;
  final Duration place;

  /// Null when the file does not say, as with a radio station.
  final Duration? length;
}

enum MediaKey { play, pause, playPause, next, previous, stop }

/// The conversation a notification is about.
typedef NoticeSubject = ({String agentId, String sessionId});

/// Things that open or show something.
abstract interface class Doors {
  /// Opens a web page, or an app through its address.
  Future<void> open(Uri address);

  /// Shows the sheet of the system to share something. Returns false when the
  /// user closed it. [subject] is for apps that know one, such as e-mail.
  ///
  /// A program in the sandbox could put a link to something else in the place of
  /// one of [paths] while the sheet is open, so what is shared are copies, or
  /// links are not followed.
  Future<bool> share({
    String? text,
    String? subject,
    List<String> paths = const [],
  });

  /// Lets the user choose files. Empty when they closed it.
  Future<List<PhoneFile>> pickFiles({bool many = true});

  /// Shows a notification that [askedBy] wants to be shown. A tap opens the
  /// conversation [about] which it is, or the app.
  Future<void> notify({
    required String askedBy,
    required String title,
    required String body,
    bool isSilent = false,
    NoticeSubject? about,
    bool isFromRoutine = false,
  });

  Future<void> vibrate();

  Future<void> torch({required bool isOn});

  /// The pages of the system's settings that can be opened here. iOS has only
  /// [SettingsPage.app] and [SettingsPage.notifications], both of this app.
  Set<SettingsPage> get settingsPages;

  Future<void> openSettings(SettingsPage page);

  /// Whether [open], [openSettings] and [Apps.open] work while the user has
  /// another app in front of them. Never on iOS.
  bool get opensFromAnywhere;
}

/// A page of the settings of the system.
enum SettingsPage {
  /// The page of this app, with its permissions.
  app,
  notifications,
  wifi,
  bluetooth,
  location,
  battery,
  display,
  sound,

  /// Whether this app may show itself above others. Then
  /// [Doors.opensFromAnywhere].
  aboveOthers,
}

abstract interface class Apps {
  /// Apps the user can open, by name. With [isAll] also those without an icon.
  /// Android only.
  Future<List<PhoneApp>> list({bool isAll = false});

  /// Whether [open] works at any time. Otherwise it does only while an agent
  /// operates the screen.
  bool get opensAlone;

  /// [id] is the one of [PhoneApp].
  Future<void> open(String id);

  /// Null where apps cannot be started in any other way.
  AppPages? get pages;
}

/// What an app does that its user has to know before an agent may use it. Such
/// an app is allowed only by name and only on the phone.
enum AppCare {
  /// It decides what apps may do, or how the phone is protected.
  rights,

  /// It installs and removes apps.
  installs,

  /// It holds passwords or codes.
  secrets,

  /// It pays or holds money.
  money,

  /// It runs commands on the phone, outside of the sandbox.
  commands,
}

@immutable
final class PhoneApp {
  const PhoneApp({
    required this.id,
    required this.name,
    this.version,
    this.isSystem = false,
    this.isProtected = false,
    this.isBrowser = false,
    this.isMessenger = false,
    this.hasIcon = true,
    this.care,
  });

  final String id;
  final String name;
  final String? version;

  /// Whether it came with the system.
  final bool isSystem;

  /// Whether agents can neither open nor operate it, whatever the user allows:
  /// this app itself, and the lock of the phone.
  final bool isProtected;

  /// Why the user decides about it by name, as the phone says it. Null for an app
  /// like any other.
  final AppCare? care;

  /// Whether it opens any web page, as far as the phone knows.
  final bool isBrowser;

  /// Whether it opens the links of a messenger in which agents can be reached,
  /// as far as the phone knows.
  final bool isMessenger;

  /// Whether the user can open it. Others only work for other apps.
  final bool hasIcon;
}

/// The Shortcuts app of Apple.
abstract interface class Shortcuts {
  /// Leaves this app for a moment and returns what the shortcut returns.
  Future<String?> run(
    String name, {
    String? input,
    Duration timeout = const Duration(minutes: 1),
    CancelToken? cancel,
  });
}
