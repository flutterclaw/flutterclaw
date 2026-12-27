import 'package:fc_client/fc_client.dart';

import '../../../app/look/origins.dart';
import '../../../words/words.dart';

export '../../../app/look/origins.dart';

/// "Ben · Telegram". Null for the user in this app.
String? authorOf(Words words, UserMessage message, String machine) => switch ((
  message.author,
  message.origin,
)) {
  (null, null) => null,
  (final author?, null) => author,
  (null, final origin?) => words.chatOriginHere(originName(origin)),
  (final author?, final origin?) => words.chatFrom(author, originName(origin)),
};
