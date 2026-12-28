import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../flow/connect_flow.dart';
import 'link_art.dart';

/// One step on the way to a machine: a picture, what this is about, what is
/// needed, and one button at the bottom.
class ConnectPage extends StatelessWidget {
  const ConnectPage({
    required this.flow,
    required this.barTitle,
    required this.onClose,
    required this.stage,
    required this.title,
    this.text,
    this.isNews = false,
    this.children = const [],
    this.action,
    super.key,
  });

  final ConnectFlow flow;
  final String barTitle;
  final VoidCallback onClose;
  final LinkStage stage;
  final String title;
  final String? text;

  /// Whether screen readers say [title] by themselves, because the step came
  /// without a tap.
  final bool isNews;

  final List<Widget> children;

  /// The main button, or one that gives up.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final fc = context.fc;
    final margin = FcWidth.of(context).margin;
    final canGoBack = flow.canGoBack;
    return PopScope(
      canPop: !canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) flow.back();
      },
      child: FcPage(
        title: barTitle,
        grouped: true,
        maxWidth: FcSpace.form,
        leading: canGoBack
            ? FcBarItem(
                id: 'back',
                label: words.appBack,
                icon: FcIcon.back,
                onPressed: flow.back,
              )
            : FcBarItem(
                id: 'close',
                label: flow.step is Connected
                    ? words.appClose
                    : words.appCancel,
                icon: FcIcon.close,
                onPressed: onClose,
              ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                margin + FcSpace.x2,
                FcSpace.x6,
                margin + FcSpace.x2,
                FcSpace.x6,
              ),
              child: Column(
                children: [
                  LinkArt(stage: stage),
                  const SizedBox(height: FcSpace.x6),
                  Semantics(
                    header: true,
                    liveRegion: isNews,
                    child: WholeWords(
                      title,
                      textAlign: TextAlign.center,
                      style: fc.type.title.copyWith(color: fc.colors.text),
                    ),
                  ),
                  if (text case final text?) ...[
                    const SizedBox(height: FcSpace.x2),
                    WholeWords(
                      text,
                      textAlign: TextAlign.center,
                      style: fc.type.body.copyWith(
                        color: fc.colors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          for (final child in children) SliverToBoxAdapter(child: child),
          const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x6)),
        ],
        bottom: switch (action) {
          null => null,
          final action => Align(
            heightFactor: 1,
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  margin,
                  FcSpace.x2,
                  margin,
                  FcSpace.x3,
                ),
                // A button that waits for input lets shine through what
                // scrolls below it.
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: fc.colors.groupedPage,
                    shape: const StadiumBorder(),
                  ),
                  child: action,
                ),
              ),
            ),
          ),
        },
      ),
    );
  }
}

/// How [way] is called on a button that switches to it.
String wayIn(Words words, SignInWay way) => switch (way) {
  SignInWay.browser => words.machinesByBrowser,
  SignInWay.key => words.machinesByKey,
  SignInWay.approval => words.machinesByApproval,
  SignInWay.setupCode || SignInWay.none => words.machinesByAsking,
};
