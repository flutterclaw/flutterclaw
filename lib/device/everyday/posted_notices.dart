import 'package:fc_native/fc_native.dart'
    show NativeErrorCode, NativeException, NativePosted, PostedAccess;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';

/// Notifications of other apps through fc_native. Android only, and only in the
/// edition that does not come from Google Play.
final class PhonePostedNotices implements PostedNotices {
  const PhonePostedNotices(this._native);

  final NativePosted _native;

  @override
  Future<List<PostedNotice>> list() => _guarded(
    'read the notifications of other apps',
    () async {
      final posted = await _native.list();
      return [
        for (final notice in posted)
          PostedNotice(
            key: notice.key,
            app: notice.appName.isEmpty ? notice.packageName : notice.appName,
            packageName: notice.packageName,
            title: notice.title,
            text: notice.text,
            postedAt: DateTime.fromMillisecondsSinceEpoch(notice.postedMillis),
            canReply: notice.canReply,
            canDismiss: notice.canDismiss,
          ),
      ]..sort((a, b) => b.postedAt.compareTo(a.postedAt));
    },
  );

  @override
  Future<void> open(String key) =>
      _guarded('open this notification', () => _native.open(key));

  @override
  Future<void> dismiss(String key) =>
      _guarded('remove this notification', () => _native.dismiss(key));

  @override
  Future<void> reply(String key, String text) =>
      _guarded('answer this notification', () => _native.reply(key, text));

  Future<T> _guarded<T>(String what, Future<T> Function() call) =>
      guard(what, () async {
        try {
          return await call();
        } on NativeException catch (error) {
          // The user would look for a switch that is on already.
          if (error.code == NativeErrorCode.off &&
              await _native.access() == PostedAccess.on) {
            throw _notConnected;
          }
          rethrow;
        }
      });

  static const PhoneUnavailable _notConnected = PhoneUnavailable(
    Obstacle.switchedOff,
    'The access to notifications is on, but Android does not give them to the '
    'app. Try again in a minute. If that does not help, the user has to switch '
    'FlutterClaw off and on again in the settings of the phone, where apps are '
    'allowed to read notifications.',
  );
}
