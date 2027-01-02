import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show trainsByName;
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// Whether the company behind [option] trains on what people write. An older
/// machine does not say it, and nobody does of a name that was typed.
bool trainsOnChats(ModelOption option) =>
    option.trainsOnChats || trainsByName(option.id);

/// Asks before [option] is used, if its company trains on what people write.
/// False if the user does not want it after all.
Future<bool> agreesTo(BuildContext context, ModelOption option) async {
  if (!trainsOnChats(option)) return true;
  final words = context.words;
  return showFcConfirm(
    context,
    title: words.pickModelTrainsAsk(option.name),
    message: words.pickModelTrainsText(option.name),
    confirm: words.pickModelTrainsUse,
  );
}
