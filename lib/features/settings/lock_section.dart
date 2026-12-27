import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_lock.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/preferences.dart';
import '../../words/words.dart';
import 'choice_sheet.dart';

/// Whether the app asks who holds the phone, and how soon it asks again.
class LockSection extends ConsumerStatefulWidget {
  const LockSection({super.key});

  @override
  ConsumerState<LockSection> createState() => _LockSectionState();
}

class _LockSectionState extends ConsumerState<LockSection> with Acting {
  /// Null until the phone has said it, which takes a moment.
  NativeLockKind? _kind;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    // The user may have set up a screen lock in the meantime.
    _life = AppLifecycleListener(onResume: () => unawaited(_look()));
    unawaited(_look());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final kind = await ref.read(lockProvider).kind();
    if (mounted) setState(() => _kind = kind);
  }

  Future<void> _turn(bool isOn) => act(() async {
    final words = context.words;
    final answer = await ref
        .read(lockProvider)
        .turn(
          isOn: isOn,
          reason: isOn
              ? words.settingsLockReasonOn
              : words.settingsLockReasonOff,
        );
    if (!mounted) return;
    switch (answer) {
      case NativeUnlock.yes || NativeUnlock.cancelled:
        break;
      case NativeUnlock.refused:
        showFcNotice(context, words.bootLockRefused);
      case NativeUnlock.noLock:
        await _look();
      case null:
        showFcNotice(context, words.bootLockFailed);
    }
  });

  Future<void> _chooseTime() async {
    final words = context.words;
    final preference = ref.read(preferencesProvider).lockAfter;
    final chosen = await showChoiceSheet(
      context,
      title: words.settingsLockAfter,
      choices: [
        for (final after in LockAfter.values)
          (value: after, title: _timeOf(words, after), subtitle: null),
      ],
      chosen: preference.value,
    );
    if (chosen != null) preference.value = chosen.value;
  }

  static String _timeOf(Words words, LockAfter after) => switch (after) {
    LockAfter.atOnce => words.settingsLockAtOnce,
    LockAfter.minute => words.settingsLockMinute,
    LockAfter.quarter => words.settingsLockQuarter,
    LockAfter.hour => words.settingsLockHour,
  };

  /// Android asks for whatever is set up there. Only a fingerprint alone is known
  /// by its name.
  static String _titleOf(
    Words words,
    NativeLockKind kind, {
    required bool isApple,
  }) => switch (kind) {
    NativeLockKind.touch when isApple => words.settingsLockTouch,
    NativeLockKind.touch => words.settingsLockFinger,
    NativeLockKind.face when isApple => words.settingsLockFace,
    NativeLockKind.optic when isApple => words.settingsLockOptic,
    NativeLockKind.code when isApple => words.settingsLockCode,
    _ => words.settingsLockScreen,
  };

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    if (kind == null) return const SizedBox.shrink();
    final words = context.words;
    final preferences = ref.watch(preferencesProvider);
    final setUp = ref.watch(lockProvider).setUpScreenLock;
    final isOn = preferences.isLocked.watch(context);
    // What is on can always be turned off.
    final canTurn = isOn || kind != NativeLockKind.none;
    return FcSection(
      footer: canTurn ? words.settingsLockNote : words.settingsLockNone,
      children: [
        FcSwitchRow(
          icon: FcIcon.lock,
          title: _titleOf(words, kind, isApple: context.fc.isApple),
          value: isOn,
          busy: isBusy(),
          onChanged: canTurn ? _turn : null,
        ),
        if (!canTurn && setUp != null)
          FcButtonRow(
            label: words.settingsLockSetUp,
            onPressed: () => unawaited(setUp()),
          ),
        if (isOn)
          FcRow(
            icon: FcIcon.timer,
            title: words.settingsLockAfter,
            value: _timeOf(words, preferences.lockAfter.watch(context)),
            onTap: _chooseTime,
          ),
      ],
    );
  }
}
