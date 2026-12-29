import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/services/notices.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// What the app may tell the user, and when.
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  /// The kinds of notices the user has switched off in the system.
  Set<NoticeSubject> _off = const {};

  /// Null where no app can show anything above others.
  bool? _mayShowAbove;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The user comes back from the settings of the system.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_read()));
    unawaited(_read());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final notices = ref.read(noticesProvider);
    final off = <NoticeSubject>{
      for (final subject in NoticeSubject.values)
        if (await notices.isOff(subject)) subject,
    };
    final mayShowAbove = await notices.mayShowAbove();
    if (!mounted) return;
    setState(() {
      _off = off;
      _mayShowAbove = mayShowAbove;
    });
  }

  Future<void> _ask() async {
    await ref.read(noticesProvider).ask();
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final notices = ref.watch(noticesProvider);
    final permission = notices.permission.watch(context);
    final showsContent = ref
        .watch(preferencesProvider)
        .flag('settings.lockScreenContent', or: true);
    return FcPage(
      title: words.settingsNotifications,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: switch (permission) {
            NoticePermission.granted => FcSection(
              children: [
                FcRow(
                  icon: FcIcon.notifications,
                  title: words.settingsNotifyOnRow,
                  subtitle: words.settingsNotifyManage,
                  value: words.settingsOn,
                  onTap: notices.openSystemSettings,
                ),
              ],
            ),
            NoticePermission.notAsked => _Invitation(
              icon: FcIcon.notifications,
              title: words.settingsNotifyAsk,
              text: words.settingsNotifyAskText,
              action: words.settingsNotifyAllow,
              onAction: _ask,
            ),
            NoticePermission.denied => _Invitation(
              icon: FcIcon.muted,
              title: words.settingsNotifyDenied,
              text: words.settingsNotifyDeniedText,
              action: words.settingsNotifyOpenSettings,
              onAction: () async => notices.openSystemSettings(),
            ),
          },
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsNotifyAbout,
            children: [
              for (final subject in NoticeSubject.values)
                _subject(context, subject, permission),
            ],
          ),
        ),
        if (_mayShowAbove case final mayShow?)
          SliverToBoxAdapter(child: _Elsewhere(isAllowed: mayShow)),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsNotifyContent,
            footer: words.settingsNotifyShowContentNote,
            children: [
              FcSwitchRow(
                title: words.settingsNotifyShowContent,
                value: showsContent.watch(context),
                onChanged: (value) => showsContent.value = value,
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  Widget _subject(
    BuildContext context,
    NoticeSubject subject,
    NoticePermission permission,
  ) {
    final words = context.words;
    final (icon, title, text) = switch (subject) {
      NoticeSubject.needsYou => (
        FcIcon.approval,
        words.settingsNotifyNeedsYou,
        words.settingsNotifyNeedsYouText,
      ),
      NoticeSubject.replies => (
        FcIcon.chats,
        words.settingsNotifyReplies,
        words.settingsNotifyRepliesText,
      ),
      NoticeSubject.routines => (
        FcIcon.routines,
        words.settingsNotifyRoutines,
        words.settingsNotifyRoutinesText,
      ),
      NoticeSubject.problems => (
        FcIcon.warning,
        words.settingsNotifyProblems,
        words.settingsNotifyProblemsText,
      ),
    };
    // Only Android has a switch for each kind, in its own settings.
    final switches =
        !context.fc.isApple && permission == NoticePermission.granted;
    return FcRow(
      icon: icon,
      title: title,
      subtitle: text,
      value: switches && _off.contains(subject) ? words.settingsOff : null,
      onTap: switches ? ref.read(noticesProvider).openSystemSettings : null,
    );
  }
}

/// What appears above other apps.
class _Elsewhere extends ConsumerWidget {
  const _Elsewhere({required this.isAllowed});

  /// By Android. The switch is on without it, so that nobody has to find both.
  final bool isAllowed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final wish = ref
        .watch(preferencesProvider)
        .flag('settings.workAbove', or: true);
    final isWanted = wish.watch(context);
    return FcSection(
      header: words.settingsNotifyElsewhere,
      footer: words.settingsNotifyAboveNote,
      children: [
        FcSwitchRow(
          title: words.settingsNotifyAbove,
          value: isWanted,
          onChanged: (value) => wish.value = value,
        ),
        if (isWanted && !isAllowed)
          FcRow(
            icon: FcIcon.settings,
            title: words.settingsNotifyAboveAllow,
            subtitle: words.settingsNotifyAboveAllowText,
            onTap: ref.read(noticesProvider).openAboveSettings,
          ),
      ],
    );
  }
}

/// The one thing to do while notifications are not allowed.
class _Invitation extends StatefulWidget {
  const _Invitation({
    required this.icon,
    required this.title,
    required this.text,
    required this.action,
    required this.onAction,
  });

  final FcIcon icon;
  final String title;
  final String text;
  final String action;
  final Future<void> Function() onAction;

  @override
  State<_Invitation> createState() => _InvitationState();
}

class _InvitationState extends State<_Invitation> with Acting {
  @override
  Widget build(BuildContext context) => FcSection(
    children: [
      FcRowSurface(
        padding: const EdgeInsets.all(FcSpace.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x3,
          children: [
            ExcludeSemantics(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FcIconView(
                  widget.icon,
                  size: FcSpace.x8,
                  color: context.colors.accent,
                ),
              ),
            ),
            Semantics(
              header: true,
              child: WholeWords(widget.title, style: context.type.title),
            ),
            WholeWords(
              widget.text,
              style: context.type.callout.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
            FcButton(
              label: widget.action,
              busy: isBusy(),
              expand: true,
              size: FcButtonSize.large,
              onPressed: () => act(widget.onAction),
            ),
          ],
        ),
      ),
    ],
  );
}
