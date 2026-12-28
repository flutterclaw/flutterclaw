import 'dart:async';

import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';
import 'attempt.dart';

/// Looks whether there is space again, and says what came of it.
Future<void> lookForSpace(BuildContext context, Storage storage) =>
    attempt(context, () async {
      final state = await storage.lookForSpace();
      if (!context.mounted) return;
      final words = context.words;
      showFcNotice(
        context,
        state.isFull ? words.linkPhoneStillFull : words.linkPhoneHasSpace,
      );
    });

/// That the agents of this phone cannot store anything. Takes no room while they
/// can.
class FullPhoneBanner extends ConsumerWidget {
  const FullPhoneBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storage = ref.watch(thisPhoneProvider).storage;
    if (!storage.data.watch(context).isFull) return const SizedBox.shrink();
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
      child: FcBanner(
        tone: FcTone.danger,
        text: joinSentences([
          words.linkPhoneCannotStore,
          words.linkPhoneFreeUp,
        ]),
        action: words.linkLookAgain,
        onAction: () => unawaited(lookForSpace(context, storage)),
      ),
    );
  }
}
