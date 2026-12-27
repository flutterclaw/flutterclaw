// Notifications of other apps, for agents the user lets read them. Android only.
// Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/posted.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Posted.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
enum PostedAccess {
  unsupported,
  off,

  /// The system asks for an extra step for apps that do not come from a store.
  restricted,
  on,
}

class PostedNotice {
  PostedNotice({
    required this.key,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.text,
    required this.subText,
    required this.category,
    required this.channelId,
    required this.postedMillis,
    required this.isOngoing,
    required this.canDismiss,
    required this.canReply,
  });

  String key;
  String packageName;
  String appName;
  String? title;
  String? text;
  String? subText;
  String? category;
  String? channelId;
  int postedMillis;
  bool isOngoing;
  bool canDismiss;
  bool canReply;
}

/// Calls fail with `off` without access and with `notFound` for a notification
/// that is gone. Our own notifications are never listed.
@HostApi()
abstract class PostedHostApi {
  /// Nothing is watched and the service stays disabled until someone listens
  /// or access was given.
  Stream<PostedEvent> events();

  PostedAccess access();

  void openAccessSettings();

  @async
  List<PostedNotice> list();

  @async
  void open(String key);

  @async
  void dismiss(String key);

  @async
  void reply(String key, String text);
}

sealed class PostedEvent {}

class PostedAccessChanged extends PostedEvent {
  PostedAccessChanged(this.access);

  PostedAccess access;
}

class PostedArrived extends PostedEvent {
  PostedArrived(this.notice);

  PostedNotice notice;
}

class PostedRemoved extends PostedEvent {
  PostedRemoved(this.key, this.packageName);

  String key;
  String packageName;
}
