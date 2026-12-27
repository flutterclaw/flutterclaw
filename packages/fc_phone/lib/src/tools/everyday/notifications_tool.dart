import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// The notifications of other apps. Android only.
final class NotificationsTool extends PhoneTool {
  const NotificationsTool();

  static const List<String> _actions = ['list', 'open', 'dismiss', 'reply'];

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.notifications)) return null;
    final refusal = refusalOf(phone, PhoneAbility.notifications);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: const {
        'list': ToolRisk.readPrivate,
        'open': ToolRisk.write,
        'dismiss': ToolRisk.control,
        'reply': ToolRisk.outbound,
      },
      descriptor: ToolDescriptor(
        name: 'notifications',
        toolset: 'phone',
        risk: ToolRisk.control,
        hasUntrustedOutput: true,
        description:
            'Notifications of other apps, such as new messages. list returns '
            'keys; open, dismiss and reply take one. reply sends to the '
            'sender at once.',
        parameters: schema(
          {
            'action': action(_actions),
            'app': string('list: only this app'),
            'limit': integer('list: default 20'),
            'key': string(),
            'title': string('dismiss and reply: the title it has'),
            'text': string('reply'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions);
    final notices = request.phone.notifications;
    if (action == 'list') {
      final app = args.text('app', max: 200)?.toLowerCase();
      final limit = args.integer('limit', min: 1, max: 50) ?? 20;
      await request.need(PhoneAbility.notifications);
      var posted = await request.wait(notices.list());
      if (app != null) {
        posted = [
          for (final notice in posted)
            if (notice.app.toLowerCase().contains(app) ||
                notice.packageName?.toLowerCase() == app)
              notice,
        ];
      }
      return answer({
        'notifications': [
          for (final notice in posted.take(limit)) _json(notice, request.zone),
        ],
        'more': posted.length > limit ? posted.length - limit : null,
      }, summary: '${posted.length} notifications');
    }
    final key = args.require('key', max: 1000);
    // As long as the card can show it, with nothing left out.
    final text = action == 'reply' ? args.require('text', max: 2000) : '';
    if (action == 'open') request.needScreen('Opening a notification');
    await request.need(PhoneAbility.notifications);
    if (action != 'open') {
      final title = args.text('title', max: 500);
      final posted = await request.wait(notices.list());
      final notice = posted.where((notice) => notice.key == key).firstOrNull;
      if (notice == null) {
        throw const PhoneToolError(
          'That notification is gone. List them again.',
        );
      }
      // The key can stand for another message by now.
      final real = notice.title ?? '';
      if (title == null && real.isNotEmpty) {
        throw const PhoneToolError('"title" is missing.');
      }
      checkMeant(title ?? '', real);
    }
    request.cancel.throwIfCancelled();
    await request.wait(switch (action) {
      'open' => notices.open(key),
      'dismiss' => notices.dismiss(key),
      _ => notices.reply(key, text),
    });
    return ToolResult(
      text: switch (action) {
        'open' => 'Opened.',
        'dismiss' => 'Dismissed.',
        _ => 'The reply was sent.',
      },
    );
  }

  static Map<String, Object?> _json(PostedNotice notice, LocalZone zone) =>
      withoutNulls({
        'key': notice.key,
        'app': cut(notice.app, 100),
        'posted_at': zone.text(notice.postedAt),
        'title': present(cut(notice.title, 200)),
        'text': present(cut(notice.text, 500)),
        if (notice.canReply) 'can_reply': true,
      });
}
