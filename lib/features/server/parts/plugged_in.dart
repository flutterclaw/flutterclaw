import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../words/words.dart';

/// What keeps a phone healthy that is always on a charger. An old phone in a
/// drawer is a good server, and its battery the first thing to go.
Future<void> showPluggedInAdvice(BuildContext context) => showFcSheet<void>(
  context,
  title: context.words.serverAdvice,
  builder: (context) => const _Advice(),
);

class _Advice extends ConsumerWidget {
  const _Advice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: FcSection(
          children: [
            for (final (title, text) in [
              (words.serverAdviceLimit, words.serverAdviceLimitWhy),
              (words.serverAdviceAir, words.serverAdviceAirWhy),
              (words.serverAdvicePlug, words.serverAdvicePlugWhy),
              if (ref.watch(factsProvider).isAndroid)
                (words.serverAdviceUpdate, words.serverAdviceUpdateWhy),
            ])
              FcRow(title: title, subtitle: text),
          ],
        ),
      ),
    );
  }
}
