import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';

/// The shape of a conversation that is about to appear.
class ChatOutline extends StatelessWidget {
  const ChatOutline({super.key});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    physics: const NeverScrollableScrollPhysics(),
    padding: MediaQuery.paddingOf(context).add(
      EdgeInsets.symmetric(
        horizontal: FcWidth.of(context).margin,
        vertical: FcSpace.x6,
      ),
    ),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.column),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x8,
          children: [
            for (final lines in const [3, 5])
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: FcSpace.x6,
                children: [
                  FractionallySizedBox(
                    alignment: AlignmentDirectional.centerEnd,
                    widthFactor: 0.6,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: context.colors.fill,
                        shape: context.fc.shape.rounded(context.fc.shape.card),
                      ),
                      child: SizedBox(height: context.fc.target),
                    ),
                  ),
                  FcSkeleton.text(lines),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}

/// The messages did not arrive, and this phone has not kept any.
class NotLoaded extends StatelessWidget {
  const NotLoaded({
    required this.machine,
    required this.trouble,
    required this.onRetry,
    super.key,
  });

  final Machine machine;
  final Trouble? trouble;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isAway =
        machine.kind != MachineKind.phone &&
        (!machine.link.watch(context).isUp ||
            trouble?.kind == TroubleKind.unreachable);
    return FcEmpty(
      icon: isAway ? FcIcon.offline : FcIcon.warning,
      title: words.chatFailedLoad,
      text: switch (trouble) {
        _ when isAway => words.chatOfflineEmpty(machine.nameIn(context)),
        final trouble? => words.trouble(trouble),
        null => null,
      },
      action: words.appTryAgain,
      onAction: onRetry,
    );
  }
}

/// The machine does not have this chat any more.
class ChatGone extends StatelessWidget {
  const ChatGone({required this.machine, this.onNew, super.key});

  final Machine machine;

  /// Begins another one.
  final VoidCallback? onNew;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcEmpty(
      icon: FcIcon.message,
      title: words.chatGone,
      text: words.chatGoneMore(machine.nameWithin(context)),
      action: onNew == null ? null : words.chatNewInstead,
      onAction: onNew,
    );
  }
}

/// The chat belongs to a machine this app does not know any more.
class MachineGone extends StatelessWidget {
  const MachineGone({super.key});

  @override
  Widget build(BuildContext context) => FcEmpty(
    icon: FcIcon.computer,
    title: context.words.chatMachineGone,
    text: context.words.chatMachineGoneMore,
  );
}
