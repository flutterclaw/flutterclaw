import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../lending_failure.dart';
import 'openclaw_desk.dart';

/// `system.notify` and `notifications.*`.
final class OpenClawNotices {
  const OpenClawNotices(this._desk);

  final OpenClawDesk _desk;

  Phone get _phone => _desk.phone;

  void offer(Offer offer) {
    offer(NodeOperations.systemNotify, LentAction.showNotice, _notify);
    offer(NodeOperations.notificationsList, .readNotifications, _list);
    offer(NodeOperations.notificationsActions, .dismissNotification, _act);
  }

  Future<void> _notify(NotifyRequest request, NodeInvocation invocation) {
    final title = shortened(request.title, 200);
    final body = shortened(request.body, 2000);
    return _desk.pass(
      NodeArea.notifications,
      invocation,
      LentAction.showNotice,
      (_, _) => _phone.doors.notify(
        askedBy: _desk.askedBy,
        title: title,
        body: body,
        isSilent:
            request.isSilent ||
            request.priority == NotificationPriority.passive,
      ),
      detail: cardLines([title, body]),
    );
  }

  Future<PostedNotifications> _list(
    NoParams _,
    NodeInvocation invocation,
  ) async {
    const closed = PostedNotifications(
      [],
      isEnabled: false,
      isConnected: false,
    );
    bool isDenied() =>
        _phone.permission(PhoneAbility.notifications) == PermissionState.denied;
    // The protocol has an answer for this that is not an error.
    if (isDenied()) return closed;
    try {
      return await _desk.pass(
        NodeArea.notifications,
        invocation,
        LentAction.readNotifications,
        (_, _) async => PostedNotifications([
          for (final notice in (await _phone.notifications.list()).take(200))
            _shape(notice),
        ]),
      );
    } on NodeCommandException {
      if (isDenied()) return closed;
      rethrow;
    }
  }

  static PostedNotification _shape(PostedNotice notice) => (
    key: notice.key,
    packageName: notice.packageName ?? notice.app,
    postedAt: notice.postedAt,
    isOngoing: !notice.canDismiss,
    isClearable: notice.canDismiss,
    title: _some(notice.title),
    text: _some(notice.text),
    subText: null,
    category: null,
    channelId: null,
  );

  /// As much as the app of OpenClaw gives.
  static String? _some(String? text) =>
      text == null ? null : shortened(text, 512);

  Future<NotificationAction> _act(
    NotificationAction action,
    NodeInvocation invocation,
  ) {
    final reply = action.replyText ?? '';
    if (reply.length > 4000 || action.key.length > 1000) {
      throw const NodeCommandException.invalid('replyText is too long');
    }
    PostedNotice? shown;
    return _desk.pass(
      NodeArea.notifications,
      invocation,
      switch (action.action) {
        NotificationActionKind.open => LentAction.openNotification,
        NotificationActionKind.dismiss => LentAction.dismissNotification,
        NotificationActionKind.reply => LentAction.answerNotification,
      },
      (_, cancel) async {
        final notices = _phone.notifications;
        final notice = await _posted(action.key);
        // Systems use a key again, so it may be about somebody else by now.
        if (shown case PostedNotice(:final app, :final title)
            when app != notice.app || title != notice.title) {
          throw const NodeCommandException.unavailable(
            'this notification has changed. Run notifications.list again.',
          );
        }
        cancel.throwIfCancelled();
        switch (action.action) {
          case NotificationActionKind.open:
            await notices.open(action.key);
          case NotificationActionKind.dismiss:
            await notices.dismiss(action.key);
          case NotificationActionKind.reply:
            await notices.reply(action.key, reply);
        }
        return action;
      },
      detail: cardLines([action.key, if (reply.isNotEmpty) '→ $reply']),
      describe: (_) async {
        final notice = shown = await _posted(action.key);
        return cardLines([
          notice.app,
          notice.title,
          if (reply.isNotEmpty) '→ $reply',
        ]);
      },
    );
  }

  Future<PostedNotice> _posted(String key) async =>
      (await _phone.notifications.list())
          .where((notice) => notice.key == key)
          .firstOrNull ??
      (throw const NodeCommandException.unavailable(
        'there is no such notification any more. Run notifications.list again.',
      ));
}
