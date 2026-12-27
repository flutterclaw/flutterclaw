/// Text for a person who decides about it: characters that hide something or
/// change how the rest looks are written out, such as `‹U+202E›`.
String withVisibleControls(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAllMapped(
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
