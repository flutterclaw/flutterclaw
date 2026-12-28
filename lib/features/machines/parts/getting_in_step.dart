import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/page_head.dart';
import '../../../app/parts/steps.dart';
import '../../../words/words.dart';
import '../flow/connect_flow.dart';
import '../flow/remedy.dart';
import 'connect_page.dart';
import 'link_art.dart';

/// The machine is being asked for access: by itself, in the browser, or by
/// somebody who sits in front of it.
class GettingInStep extends StatelessWidget {
  const GettingInStep({
    required this.flow,
    required this.step,
    required this.barTitle,
    required this.onClose,
    super.key,
  });

  final ConnectFlow flow;
  final GettingIn step;
  final String barTitle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final name = step.door.name;
    final (title, text, more) = switch (step.state) {
      SignInInBrowser(number: final number?) => (
        words.machinesCompare,
        words.machinesCompareWhy,
        _Number(number),
      ),
      SignInInBrowser() => (
        words.machinesInBrowser,
        words.machinesInBrowserWhy(name),
        null,
      ),
      SignInWaitsForApproval(:final requestId, :final command) => (
        words.machinesAcceptThere(name),
        words.machinesAcceptWhy,
        CopyLine(
          commandToAccept(suggested: command, requestId: requestId),
          label: words.machinesRunThere,
        ),
      ),
      _ => (words.machinesConnectingTo(name), null, null),
    };
    return ConnectPage(
      flow: flow,
      barTitle: barTitle,
      onClose: onClose,
      stage: LinkStage.reaching,
      title: title,
      text: text,
      isNews: true,
      action: FcButton(
        label: words.appCancel,
        kind: FcButtonKind.secondary,
        size: FcButtonSize.large,
        expand: true,
        onPressed: flow.back,
      ),
      children: [if (more != null) Inset(child: more)],
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.number);

  final String number;

  @override
  Widget build(BuildContext context) => FcCard(
    child: WholeWords(
      number,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      style: context.type.hero.copyWith(
        color: context.colors.text,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}
