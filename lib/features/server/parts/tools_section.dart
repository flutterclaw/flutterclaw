import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';

/// What the agents work with and only some people need to know of: their Linux.
class ServerTools extends ConsumerWidget {
  const ServerTools({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final linux = ref.watch(linuxProvider).state.watch(context);
    return FcSection(
      children: [
        FcRow(
          icon: FcIcon.terminal,
          iconTile: true,
          title: words.phoneLinux,
          subtitle: switch (linux) {
            LinuxUnsupported() => words.phoneLinuxCannot,
            LinuxMissing() => words.phoneLinuxMissing,
            LinuxInstalling(:final done) => words.phoneLinuxInstalling(
              words.percent(done),
            ),
            LinuxReady(:final version) => version,
            LinuxBroken() => words.phoneLinuxBroken,
          },
          subtitleTone: linux is LinuxBroken ? FcTone.danger : null,
          selected: context.showsBeside(const LinuxSpot()),
          onTap: () => context.open(const LinuxSpot()),
        ),
      ],
    );
  }
}
