import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';

/// That messages only come in while the phone lets the app run, and what that
/// means here.
class BackgroundNote extends ConsumerWidget {
  const BackgroundNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: FcBanner(
            tone: FcTone.info,
            text: isAndroid
                ? words.channelsBackgroundAndroid
                : words.channelsBackgroundIos,
            action: isAndroid ? words.channelsBackgroundSetUp : null,
            onAction: isAndroid
                ? () => context.open(const ThisPhoneSpot())
                : null,
          ),
        ),
      ),
    );
  }
}
