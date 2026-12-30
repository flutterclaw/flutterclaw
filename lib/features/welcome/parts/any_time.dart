import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/notices.dart' show NoticePermission;
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../../server/background.dart';
import '../../server/power_mode.dart';
import 'moving.dart' show WelcomeHeading;

/// What the assistant needs so that it can help while the app is closed. Nothing
/// here has to be allowed to go on.
class AnyTimeView extends ConsumerWidget {
  const AnyTimeView({this.name, super.key});

  /// Of the agent that was just named. Null when the user comes back to this
  /// page, or from version 1 with one or several.
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    final phone = ref.watch(thisPhoneProvider);
    final settings = phone.settings;
    settings.all.watch(context);
    final isOn = PowerMode.of(settings).isOn;
    final agents = phone.agents.all.watch(context);
    final name = this.name ?? (agents.length == 1 ? agents.single.name : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WelcomeHeading(
          title: !isOn || name == null
              ? words.bootStayOnTitle
              : name == words.welcomeDefaultName
              ? words.welcomeAnyTimeUsual
              : words.welcomeAnyTime(name),
          text: !isOn
              ? words.serverSwitchOff
              : isAndroid
              ? words.welcomeAnyTimeAbout
              : words.welcomeAnyTimeAboutApple,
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
                  title: words.welcomeAllowBackground,
                  why: words.welcomeAllowBackgroundWhy,
                  isAllowed: isFree,
                  onAllow: () => unawaited(
                    attempt(
                      context,
                      ref.read(outsideProvider).askForBackground,
                    ),
                  ),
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
      title: words.welcomeAllowNotices,
      why: words.welcomeAllowNoticesWhy,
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
    iconTone: isAllowed ? FcTone.success : FcTone.info,
    title: title,
    subtitle: isAllowed ? context.words.welcomeAllowed : why,
    subtitleTone: isAllowed ? FcTone.success : null,
    onTap: isAllowed ? null : onAllow,
  );
}
