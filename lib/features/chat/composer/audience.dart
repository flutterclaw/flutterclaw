import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/origins.dart';
import '../../../app/parts/who_is_you.dart';
import '../../../words/words.dart';

/// Whether the answer also goes to the messenger that the chat of [details]
/// belongs to. Null where nobody but the user can read it.
FcAudience? audienceOf(
  BuildContext context,
  ChatHandle handle,
  ChatDetails details,
) {
  final messenger = details.messenger;
  if (messenger == null) return null;
  final words = context.words;
  final isShared = details.isShared;
  final name = originName(messenger.channel);
  // They chose what they are called.
  final others = switch (words.channelName(messenger.name, '')) {
    final who? => words.chatAlsoTo(who, name),
    null => words.chatAlsoToChat(name),
  };
  return FcAudience(
    label: isShared ? others : words.chatOnlyHere,
    hint: words.chatAudience,
    isShared: isShared,
    choices: [
      FcAction(
        label: words.chatOnlyHere,
        subtitle: words.chatOnlyHereText(name),
        icon: FcIcon.lock,
        selected: !isShared,
        onSelected: () => handle.setShared(isShared: false),
      ),
      FcAction(
        label: others,
        subtitle: words.chatAlsoToText,
        icon: FcIcon.message,
        selected: isShared,
        onSelected: () => handle.setShared(isShared: true),
      ),
    ],
  );
}
