import '../shared/signs.dart';

/// Slack knows emoji by name. What is not in here an agent can give by its name,
/// which is also the way to the emoji of a workspace.
const Map<String, String> _names = {
  '👍': '+1',
  '👎': '-1',
  '👀': 'eyes',
  '✅': 'white_check_mark',
  '✔': 'heavy_check_mark',
  '❌': 'x',
  '❤': 'heart',
  '🔥': 'fire',
  '🎉': 'tada',
  '👏': 'clap',
  '🙌': 'raised_hands',
  '🙏': 'pray',
  '👌': 'ok_hand',
  '🤝': 'handshake',
  '💪': 'muscle',
  '👋': 'wave',
  '✍': 'writing_hand',
  '🫡': 'saluting_face',
  '😀': 'grinning',
  '😁': 'grin',
  '😂': 'joy',
  '🤣': 'rolling_on_the_floor_laughing',
  '😄': 'smile',
  '😅': 'sweat_smile',
  '🙂': 'slightly_smiling_face',
  '😊': 'blush',
  '😉': 'wink',
  '😍': 'heart_eyes',
  '🥰': 'smiling_face_with_3_hearts',
  '😘': 'kissing_heart',
  '😎': 'sunglasses',
  '🤩': 'star-struck',
  '🥳': 'partying_face',
  '🤔': 'thinking_face',
  '🤯': 'exploding_head',
  '😮': 'open_mouth',
  '😱': 'scream',
  '😢': 'cry',
  '😭': 'sob',
  '😞': 'disappointed',
  '😡': 'rage',
  '😴': 'sleeping',
  '🤗': 'hugging_face',
  '🤷': 'shrug',
  '🤦': 'face_palm',
  '💯': '100',
  '⭐': 'star',
  '✨': 'sparkles',
  '⚡': 'zap',
  '🚀': 'rocket',
  '💡': 'bulb',
  '💔': 'broken_heart',
  '🏆': 'trophy',
  '⏳': 'hourglass_flowing_sand',
  '⚠': 'warning',
  '❓': 'question',
  '❗': 'exclamation',
  '👻': 'ghost',
  '🤖': 'robot_face',
  '🐛': 'bug',
  '☕': 'coffee',
  '🍕': 'pizza',
};

Iterable<String> get slackSigns => _names.keys;

final RegExp _name = RegExp(r"^:?([a-z0-9_+'-]{1,100}):?$");

/// The name of [sign], or null when it is not known.
String? slackNameOf(String sign) {
  final plain = plainSign(sign);
  return _names[plain] ??
      _name.firstMatch(plain)?[1] ??
      _names[nearSign(plain)];
}
