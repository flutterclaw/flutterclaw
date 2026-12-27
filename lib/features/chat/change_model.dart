import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// Gives [chat] another model. Some machines ask first, for example about one
/// that costs a lot, and the user sees that question on [page].
///
/// False if the user does not want it after all.
Future<bool> changeModel(
  BuildContext page,
  ChatHandle chat,
  ModelOption model,
) async {
  try {
    await chat.setModel(model);
  } on Trouble catch (trouble) {
    final question = trouble.question;
    if (question == null) rethrow;
    if (!page.mounted) return false;
    final words = page.words;
    final isAgreed = await showFcConfirm(
      page,
      title: words.chatModelAsk(model.name),
      message: question.trim().isEmpty ? null : words.revealed(question),
      confirm: words.chatModelUse,
    );
    if (!isAgreed) return false;
    // The same once more means yes.
    await chat.setModel(model);
  }
  return true;
}
