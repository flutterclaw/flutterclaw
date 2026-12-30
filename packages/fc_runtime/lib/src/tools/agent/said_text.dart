import 'package:timezone/timezone.dart' as tz;

import '../../api/session.dart';
import '../../engine/system_prompt.dart' show isGroupChat, isWithStranger;
import '../../engine/texts.dart' show DisplayKind, authorLabel;
import '../../kernel/kernel.dart';
import '../../kernel/zones.dart';
import '../../services/delivery/owners_chat.dart';
import '../text_window.dart';

/// How earlier conversations stand in the result of `session_search`: who said
/// what, and when. Days and times are those where the user is, because the agent
/// knows the days there and people ask by them.
final class SaidText {
  SaidText(this._kernel);

  static const int _maxChars = 1500;

  final Kernel _kernel;

  late final tz.Location zone = zoneOrUtc(_kernel.host.status.timeZone);

  /// Once in each result.
  String get zoneNote => 'Times are in ${zone.name}.';

  DateTime localOf(DateTime moment) => wallClock(moment, zone);

  String minuteOf(DateTime moment) =>
      localOf(moment).toIso8601String().substring(0, 16);

  /// For the model to go on from there. The next one for [isEnd], so that nothing
  /// of the second [moment] is in is left out.
  String secondOf(DateTime moment, {bool isEnd = false}) =>
      localOf(isEnd ? moment.add(const Duration(seconds: 1)) : moment)
          .toIso8601String()
          .substring(0, 19);

  String heading(SessionRecord session) {
    final isGroup = isGroupChat(session) && !isWithStranger(session);
    final name = session.title ?? session.contactName ?? 'Untitled';
    return '- ${session.id} (${minuteOf(session.startedAt)}, '
        '${session.source}${isGroup ? ' group' : ''}) ${oneLine(name, 100)}';
  }

  /// [messages] of [session], with the day before the first one of each.
  Iterable<String> byDay(
    SessionRecord session,
    Iterable<MessageRecord> messages,
  ) sync* {
    String? last;
    for (final message in messages) {
      final day = minuteOf(message.at).substring(0, 10);
      if (day != last) yield '[$day]';
      last = day;
      yield lineOf(session, message);
    }
  }

  String lineOf(SessionRecord session, MessageRecord message) =>
      '#${message.id} ${speakerOf(session, message)}: '
      '${wordsOf(message, _maxChars)}';

  /// What [message] says, and what came with it.
  static String wordsOf(MessageRecord message, int maxChars) => [
    middleCut(message.text.trim(), maxChars),
    if (message.media.isNotEmpty)
      '(attached: ${oneLine([for (final part in message.media) part.name ?? (part.isVoiceNote ? 'voice note' : part.mimeType)].join(', '), 200)})',
  ].where((text) => text.isNotEmpty).join(' ');

  String speakerOf(SessionRecord session, MessageRecord message) => _speaker(
    session,
    role: message.role,
    author: message.authorName,
    isSummary: message.displayKind == DisplayKind.compaction,
  );

  String speakerOfHit(SearchHit hit) => _speaker(
    hit.session,
    role: hit.role ?? 'unknown',
    author: hit.authorName,
    isSummary: hit.isSummary,
  );

  /// Only the owner is "user". Others stand in brackets, as in the conversation
  /// itself, so that nobody can pass for the user or the agent by their name.
  String _speaker(
    SessionRecord session, {
    required String role,
    required String? author,
    required bool isSummary,
  }) {
    if (isSummary) return 'summary';
    if (role != 'user') return role;
    if (_ofTasks.contains(session.source)) return 'task';
    final name = authorLabel(author);
    if (name.isNotEmpty) return '[$name]';
    return _contacts[session.id] ??= _contactOf(session);
  }

  /// Nobody writes there: the first message is what the agent was to do.
  static const Set<String> _ofTasks = {
    SessionSource.cron,
    SessionSource.subagent,
    SessionSource.tool,
  };

  final Map<String, String> _contacts = {};

  /// Whom the messages of [session] are from that say no name.
  String _contactOf(SessionRecord session) {
    if (session.chatId == null) return 'user';
    final isWithOne = !isGroupChat(session) || isWithStranger(session);
    if (isWithOne) {
      final owner = idsOn(_kernel, session.source);
      if (owner.isEmpty || isChatWith(_kernel, session, owner)) return 'user';
    }
    final name = isWithOne ? authorLabel(session.contactName) : '';
    return name.isEmpty ? '[somebody]' : '[$name]';
  }
}
