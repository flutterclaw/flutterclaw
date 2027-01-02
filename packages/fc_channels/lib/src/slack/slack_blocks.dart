import 'package:fc_core/fc_core.dart';

import '../core/text.dart';

/// Blocks of incoming messages, written as Slack writes its `text`, so that the
/// result goes through `slackToText` like any other text.
///
/// The `text` of a message leaves tables out, and apps may send only blocks.

/// How many characters of the tables are read. Somebody can paste a whole
/// spreadsheet.
const slackTableLimit = 4000;

/// Everything that stands in [blocks].
String textOfBlocks(List<JsonMap> blocks) =>
    [for (final block in blocks) _block(block)]
        .where((it) => it.trim().isNotEmpty)
        .join('\n');

/// The tables among [blocks], a line for each row. Says when something is left
/// out. Empty without tables.
String tablesIn(List<JsonMap> blocks) {
  final lines = <String>[];
  var length = 0;
  for (final block in blocks) {
    if (block.str('type') != 'table') continue;
    for (final row in block.list('rows')) {
      if (row is! List) continue;
      final cells = [for (final cell in row) _cell(cell)];
      if (cells.every((cell) => cell.isEmpty)) continue;
      final line = cells.join(' | ');
      final left = slackTableLimit - length;
      if (line.length > left) {
        // One row can be longer than everything that is read.
        if (lines.isEmpty) lines.add(shorten(line, left));
        return [...lines, '[The rest of the table is left out]'].join('\n');
      }
      lines.add(line);
      length += line.length + 1;
    }
  }
  return lines.join('\n');
}

/// The blocks of the message that [attachment] shares.
List<JsonMap> sharedBlocks(JsonMap attachment) {
  final blocks = [
    for (final it in attachment.objects('message_blocks'))
      ...?it.object('message')?.objects('blocks'),
  ];
  return blocks.isEmpty ? attachment.objects('blocks') : blocks;
}

/// The blocks that whoever wrote [message] put into it. Slack also keeps a table
/// that somebody pasted in an attachment of its own. The attachments with
/// anything else are previews of links, which other people and apps write.
List<JsonMap> ownBlocks(JsonMap message) => [
  ...message.objects('blocks'),
  for (final attachment in message.objects('attachments'))
    if (!_marksOfOthers.any((key) => _isSet(attachment[key])))
      if (attachment.objects('blocks') case final blocks
          when blocks.every((block) => block.str('type') == 'table'))
        ...blocks,
];

const _marksOfOthers = [
  'is_share',
  'is_msg_unfurl',
  'is_app_unfurl',
  'app_unfurl_url',
  'original_url',
  'from_url',
  'app_id',
  'bot_id',
  'author_name',
  'service_name',
  'pretext',
  'title',
  'text',
  'footer',
];

bool _isSet(Object? value) => value != null && value != false && value != '';

/// A cell is a piece of plain text or a small `rich_text`. It may not begin a
/// new row.
String _cell(Object? json) => json is! Map<String, Object?>
    ? ''
    : oneLine(json.str('type') == 'rich_text' ? _block(json) : _piece(json));

String _block(JsonMap block) => switch (block.str('type')) {
  'section' || 'header' || 'context' => [
    ?block.object('text'),
    ...block.objects('fields'),
    ...block.objects('elements'),
  ].map(_piece).where((it) => it.isNotEmpty).join('\n'),
  'table' => tablesIn([block]),
  'rich_text' => block.objects('elements').map(_richPart).join('\n'),
  _ => '',
};

String _richPart(JsonMap part) {
  final elements = part.objects('elements');
  return switch (part.str('type')) {
    'rich_text_list' => [
      for (final (index, item) in elements.indexed)
        '${part.str('style') == 'ordered' ? '${index + 1}.' : '-'} '
            '${_richPart(item)}',
    ].join('\n'),
    'rich_text_quote' =>
      elements.map(_piece).join().split('\n').map((it) => '> $it').join('\n'),
    'rich_text_preformatted' => '```\n${elements.map(_piece).join()}\n```',
    _ => elements.map(_piece).join(),
  };
}

/// What stands within a line: a text object, or an element of a `rich_text`.
String _piece(JsonMap json) {
  final text = json.str('text');
  switch (json.str('type')) {
    case 'rich_text_section':
      return _richPart(json);
    case 'mrkdwn':
      return text ?? '';
    case 'user':
      return '<@${json.str('user_id')}>';
    case 'channel':
      return '<#${json.str('channel_id')}>';
    case 'usergroup':
      return '<!subteam^${json.str('usergroup_id')}>';
    case 'broadcast':
      return '<!${json.str('range') ?? 'here'}>';
    case 'emoji':
      return ':${json.str('name')}:';
    case 'link':
      final url = _escaped(json.str('url') ?? '').replaceAll('|', '%7C');
      if (url.isEmpty) return _escaped(text ?? '');
      return text == null || text.isEmpty
          ? '<$url>'
          : '<$url|${_escaped(text.replaceAll('\n', ' '))}>';
    default:
      final value = json['value'];
      return _escaped(
        text ??
            json.str('fallback') ??
            (value is num || value is String ? '$value' : ''),
      );
  }
}

String _escaped(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
