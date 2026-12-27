import 'package:fc_native/fc_native.dart' show NativePosted;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';

/// Notifications of other apps through fc_native. Android only, and only in the
/// edition that does not come from Google Play.
final class PhonePostedNotices implements PostedNotices {
  const PhonePostedNotices(this._native);

  final NativePosted _native;

  @override
  Future<List<PostedNotice>> list() => guard(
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
      guard('open this notification', () => _native.open(key));

  @override
  Future<void> dismiss(String key) =>
      guard('remove this notification', () => _native.dismiss(key));

  @override
  Future<void> reply(String key, String text) =>
      guard('answer this notification', () => _native.reply(key, text));
}
