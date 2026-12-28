import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'chat_scope.dart';
import 'file_look.dart';

/// Pictures and files the agent has made. Pictures stand together, recordings play
/// where they are, and every file has a card with what can be done with it.
class MadeFiles extends StatelessWidget {
  const MadeFiles(this.files, {super.key});

  final List<ChatFile> files;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final acts = ChatScope.of(context).acts;
    final looks = [
      for (final file in files)
        attachmentOf(words, file, sound: acts.sounds.of(file)),
    ];
    final pictures = [
      for (final look in looks)
        if (look.isPicture) look,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x2,
      children: [
        if (pictures.isNotEmpty)
          FcAttachmentGrid(
            attachments: pictures,
            onOpen: (picture) => acts.open(
              files.firstWhere((file) => file.id == picture.id),
              among: files,
            ),
          ),
        for (final (index, file) in files.indexed)
          if (looks[index].sound case final sound?)
            FcVoiceMessage(
              attachment: looks[index],
              sound: sound,
              actions: acts.actionsOf(file),
            )
          else if (!looks[index].isPicture)
            FcFileCard(
              attachment: looks[index],
              onOpen: () => acts.open(file),
              actions: acts.actionsOf(file),
            ),
      ],
    );
  }
}
