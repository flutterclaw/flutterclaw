import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/parts/mark.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/notices.dart' show NoticePermission;
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../server/background.dart';
import '../../server/parts/messengers_section.dart' show offeredFirst;
import '../../server/power_mode.dart';
import 'moving.dart' show WelcomeHeading;

/// This phone is a server from now on, and what it needs for that. Nothing here
/// has to be allowed to go on.
class NowServerView extends ConsumerWidget {
  const NowServerView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final isOn = PowerMode.of(settings).isOn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WelcomeHeading(
          title: isOn ? words.welcomeServer : words.bootStayOnTitle,
          text: !isOn
              ? words.serverSwitchOff
              : isAndroid
              ? words.welcomeServerAbout
              : words.welcomeServerAboutApple,
        ),
        WithBackground(
          builder: (context, background) => FcSection(
            margin: const EdgeInsets.only(top: FcSpace.x6),
            children: [
              // Version 1 may have brought a choice, which can be another one now.
              if (settings[PowerMode.path] != null)
                FcSwitchRow(
                  icon: FcIcon.timer,
                  iconTone: FcTone.neutral,
                  title: words.serverSwitch,
                  value: isOn,
                  onChanged: (isOn) => unawaited(
                    attempt(
                      context,
                      () => settings.set(
                        PowerMode.path,
                        (isOn ? PowerMode.always : PowerMode.off).setting,
                      ),
                    ),
                  ),
                ),
              const _Notices(),
              if (background.isFree case final isFree? when isOn)
                _Permission(
                  icon: FcIcon.battery,
                  title: words.welcomeServerBattery,
                  why: words.welcomeServerBatteryWhy,
                  isAllowed: isFree,
                  onAllow: () => unawaited(
                    attempt(
                      context,
                      ref.read(outsideProvider).askForBackground,
                    ),
                  ),
                ),
              if (!isAndroid)
                FcRow(
                  icon: FcIcon.server,
                  iconTone: FcTone.info,
                  title: words.serverMode,
                  subtitle: words.serverModeWhy,
                  onTap: () => context.cover(const ServerModeCover()),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Notices extends ConsumerWidget {
  const _Notices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final notices = ref.watch(noticesProvider);
    final permission = notices.permission.watch(context);
    return _Permission(
      icon: FcIcon.notifications,
      title: words.welcomeServerNotices,
      why: words.welcomeServerNoticesWhy,
      isAllowed: permission == NoticePermission.granted,
      // Nobody is asked by the system a second time.
      onAllow: permission == NoticePermission.notAsked
          ? () => unawaited(notices.ask())
          : notices.openSystemSettings,
    );
  }
}

class _Permission extends StatelessWidget {
  const _Permission({
    required this.icon,
    required this.title,
    required this.why,
    required this.isAllowed,
    required this.onAllow,
  });

  final FcIcon icon;
  final String title;
  final String why;
  final bool isAllowed;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) => FcRow(
    icon: isAllowed ? FcIcon.done : icon,
    iconTone: isAllowed ? FcTone.success : FcTone.needsYou,
    title: title,
    subtitle: isAllowed ? context.words.welcomeServerAllowed : why,
    subtitleTone: isAllowed ? FcTone.success : null,
    onTap: isAllowed ? null : onAllow,
  );
}

/// The messengers in which people can write to their agents. The app is the
/// other way, on the button below.
class WriteWhereView extends ConsumerWidget {
  const WriteWhereView({required this.onMessenger, super.key});

  final ValueChanged<ChannelView> onMessenger;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final all = ref.watch(thisPhoneProvider).channels.all.watch(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WelcomeHeading(
          title: words.welcomeWrite,
          text: words.welcomeWriteAbout,
        ),
        FcSection(
          margin: const EdgeInsets.only(top: FcSpace.x6),
          children: [
            for (final channel in offeredFirst(all))
              FcRow(
                leading: Mark.channel(channel.id, name: channel.name),
                title: channel.name,
                onTap: () => onMessenger(channel),
              ),
          ],
        ),
      ],
    );
  }
}
