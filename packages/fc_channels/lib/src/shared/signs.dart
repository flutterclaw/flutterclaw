/// Emoji in the form in which they can be compared: without the mark that asks
/// for color, and without the color of a skin.
String plainSign(String sign) => sign.trim().replaceAll(
  RegExp('[\u{FE0F}\u{1F3FB}-\u{1F3FF}]', unicode: true),
  '',
);

final RegExp _emoji = RegExp(
  r'^(?:\p{RI}{2}|[0-9#*]\uFE0F?\u20E3|'
  r'\p{Extended_Pictographic}[\uFE0F\p{Emoji_Modifier}]*[\u{E0020}-\u{E007F}]*'
  r'(?:\u200D\p{Extended_Pictographic}[\uFE0F\p{Emoji_Modifier}]*)*)$',
  unicode: true,
);

/// Whether [sign] is one emoji and nothing else. Messengers that take any emoji
/// ignore other text without a word.
bool isEmoji(String sign) => _emoji.hasMatch(sign.trim());

/// What to offer in place of something that is no emoji.
const String someEmoji = '👍 ❤️ 😂 😮 😢 🙏 …';

/// The sign with which a message is marked as seen, which is the one to take away
/// when no other is known.
const String seenSign = '\u{1F440}';

/// What says nearly the same as [sign], for a messenger that does not have it.
String nearSign(String sign) => _near[plainSign(sign)] ?? plainSign(sign);

const Map<String, String> _near = {
  '✅': '👍',
  '✔': '👍',
  '☑': '👍',
  '🆗': '👌',
  '❌': '👎',
  '✖': '👎',
  '🚫': '👎',
  '😂': '🤣',
  '😆': '🤣',
  '😹': '🤣',
  '😀': '😁',
  '😃': '😁',
  '😄': '😁',
  '😅': '😁',
  '🙂': '😁',
  '😊': '🥰',
  '☺': '🥰',
  '♥': '❤',
  '🧡': '❤',
  '💛': '❤',
  '💚': '❤',
  '💙': '❤',
  '💜': '❤',
  '🖤': '❤',
  '🤍': '❤',
  '🤎': '❤',
  '🩷': '❤',
  '💖': '❤',
  '💗': '❤',
  '💕': '❤',
  '💞': '❤',
  '😮': '😱',
  '😲': '😱',
  '😯': '😱',
  '🙁': '😢',
  '☹': '😢',
  '😞': '😢',
  '😔': '😢',
  '🥺': '😢',
  '😠': '😡',
  '🥳': '🎉',
  '🎊': '🎉',
  '🙌': '👏',
  '🤞': '🙏',
  '⭐': '🤩',
  '🌟': '🤩',
  '✨': '🤩',
  '🚀': '🔥',
  '💪': '🔥',
  '👋': '🤗',
  '🥇': '🏆',
  '🤦': '🤷',
  '😬': '😨',
  '🤢': '🤮',
};
