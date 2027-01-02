/// Slack's markup in incoming text, turned into what a person sees.
///
/// [name] gives the display name of a user id when it is known. Mentions of
/// [botUserId] are removed.
String slackToText(
  String text, {
  required String botUserId,
  String? Function(String userId)? name,
}) => text
    .replaceAllMapped(_token, (match) {
      final body = match[1]!;
      final bar = body.indexOf('|');
      final target = bar < 0 ? body : body.substring(0, bar);
      final label = bar < 0 ? null : body.substring(bar + 1);
      if (target.startsWith('@')) {
        final id = target.substring(1);
        return id == botUserId ? '' : '@${label ?? name?.call(id) ?? id}';
      }
      if (target.startsWith('#')) {
        return '#${label ?? target.substring(1)}';
      }
      if (target.startsWith('!')) {
        // `<!subteam^S1|@team>`, `<!date^…|fallback>`, `<!here>`.
        if (label != null) return label;
        return '@${target.substring(1).split('^').first}';
      }
      if (label == null) return target;
      final address = target.startsWith('mailto:')
          ? target.substring(7)
          : target;
      return label == address ? label : '[$label]($target)';
    })
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .trim();

final _token = RegExp(r'<([^<>\n]+)>');

/// Whether [text] mentions the user.
bool mentionsUser(String text, String userId) =>
    text.contains('<@$userId>') || text.contains('<@$userId|');

/// The user ids mentioned in [text].
Iterable<String> mentionedUsers(String text) =>
    _mention.allMatches(text).map((match) => match[1]!);

final _mention = RegExp(r'<@([A-Z0-9]+)[>|]');

/// Whether [text] calls on people or groups.
bool namesOthers(String text) =>
    mentionedUsers(text).isNotEmpty || _broadcast.hasMatch(text);

final _broadcast = RegExp('<!(?=channel|here|everyone|subteam)');

/// Outgoing text that cannot notify a whole channel or user group. A zero
/// width space keeps Slack from reading the control sequence.
String withoutBroadcasts(String text) =>
    text.replaceAll(_broadcast, '<\u200b!');
