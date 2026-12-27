import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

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

  /// Between 0 and 1. Null where an app cannot tell or change it.
  Future<double?> volume([double? value]);
}

enum MediaKey { play, pause, playPause, next, previous, stop }

/// Things that open or show something.
abstract interface class Doors {
  /// Opens a web page, or an app through its address.
  Future<void> open(Uri address);

  /// Shows the sheet of the system to share something. Returns false when the
  /// user closed it.
  Future<bool> share({String? text, List<String> paths = const []});

  /// Lets the user choose files. Empty when they closed it.
  Future<List<PhoneFile>> pickFiles({bool many = true});

  /// Shows a notification that [askedBy] wants to be shown.
  Future<void> notify({
    required String askedBy,
    required String title,
    required String body,
    bool isSilent = false,
  });

  Future<void> vibrate();

  Future<void> torch({required bool isOn});
}

abstract interface class Apps {
  /// Apps the user can open, by name. Android only.
  Future<List<PhoneApp>> list();

  /// [id] is the one of [PhoneApp].
  Future<void> open(String id);
}

@immutable
final class PhoneApp {
  const PhoneApp({required this.id, required this.name, this.version});

  final String id;
  final String name;
  final String? version;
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
