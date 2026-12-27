import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../files/edit/diff.dart';
import '../text_window.dart';

/// [facts] for a person who decides about them: nothing in them is hidden,
/// names stand on one line, and nothing is so long that it could not be sent to
/// a client.
ActionFacts shownFacts(ActionFacts facts, Phrases say) => ActionFacts(
  operation: _name(facts.operation, say),
  content: switch (facts.content) {
    final content? => withVisibleControls(
      middleCut(content, _maxContent, say: say),
      say,
    ),
    null => null,
  },
  recipients: [
    for (final recipient in facts.recipients.take(_maxRecipients))
      ?_name(recipient, say),
    if (facts.recipients.length - _maxRecipients case final more when more > 0)
      say('… and {count} more', {'count': more}),
  ],
  path: _name(facts.path, say),
  diff: switch (facts.diff) {
    final diff? => withVisibleControls(
      shortDiff(diff, maxLength: _maxDiff, say: say),
      say,
    ),
    null => null,
  },
  site: _name(facts.site, say),
  runsOn: _name(facts.runsOn, say),
  canBeUndone: facts.canBeUndone,
);

const int _maxContent = 8000;
const int _maxDiff = 24000;
const int _maxRecipients = 50;

String? _name(String? text, Phrases say) => switch (text?.trim()) {
  null || '' => null,
  final text => oneLine(withVisibleControls(text, say), 500),
};

/// Text for a person who decides about it: characters that hide something or
/// change how the rest looks are written out, such as `‹U+202E›`. What
/// [Phrases.setOff] has closed in for a language written from right to left
/// stays closed in.
String withVisibleControls(String text, [Phrases say = const Phrases()]) =>
    say.isRightToLeft
    ? text
          .replaceAll('\r\n', '\n')
          .split('\n')
          .map(
            (line) =>
                withoutTurns(line).splitMapJoin(_closing, onNonMatch: _visible),
          )
          .join('\n')
    : _visible(text.replaceAll('\r\n', '\n'));

/// The two characters around a value that was set off.
final RegExp _closing = RegExp('[\u2068\u2069]');

String _visible(String text) => text.replaceAllMapped(
  _hidden,
  (match) =>
      '‹U+${match[0]!.runes.first.toRadixString(16).toUpperCase().padLeft(4, '0')}›',
);

/// Controls except line breaks and tabs, marks for the direction of text, and
/// characters without a width. The joiners that emoji and some scripts need are
/// only written out next to plain ASCII, where they have no use.
final RegExp _hidden = RegExp(
  '[\\u0000-\\u0008\\u000b-\\u001f\\u007f-\\u009f\\u00ad\\u061c\\u115f\\u1160'
  '\\u180e\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u206f\\u3164\\ufeff'
  '\\ufff9-\\ufffb]'
  '|[\\u{E0000}-\\u{E007F}]'
  '|(?<=[\\u0021-\\u007e])[\\u200c\\u200d]|[\\u200c\\u200d](?=[\\u0021-\\u007e])',
  unicode: true,
);
