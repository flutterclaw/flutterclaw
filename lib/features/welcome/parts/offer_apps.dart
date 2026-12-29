import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import 'moving.dart' show WelcomeHeading;

/// That an agent can use the other apps of the phone, before its first chat.
class OfferAppsView extends StatelessWidget {
  const OfferAppsView(this.agent, {super.key});

  final String agent;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return WelcomeHeading(
      title: words.welcomeAppsTitle(agent),
      text: words.welcomeAppsAbout(agent),
    );
  }
}

class OfferAppsActions extends StatelessWidget {
  const OfferAppsActions({
    required this.onHow,
    required this.onLater,
    super.key,
  });

  final VoidCallback onHow;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: FcSpace.x2,
      children: [
        FcButton(
          label: words.welcomeAppsHow,
          size: FcButtonSize.large,
          expand: true,
          onPressed: onHow,
        ),
        FcButton(
          label: words.welcomeAppsLater,
          kind: FcButtonKind.plain,
          onPressed: onLater,
        ),
      ],
    );
  }
}
