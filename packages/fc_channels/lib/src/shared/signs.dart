/// Emoji in the form in which they can be compared: without the mark that asks
/// for color, and without the color of a skin.
String plainSign(String sign) => sign.trim().replaceAll(
  RegExp('[\u{FE0F}\u{1F3FB}-\u{1F3FF}]', unicode: true),
  '',
);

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
