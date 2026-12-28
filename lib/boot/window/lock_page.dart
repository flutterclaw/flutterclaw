import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_lock.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';

/// The door from outside: whose it is, and how to open it. It says nothing about
/// what is behind.
class LockPage extends StatelessWidget {
  const LockPage({required this.lock, super.key});

  static const double _orb = 112;
  static const double _button = 360;

  final AppLock lock;

  @override
  Widget build(BuildContext context) {
    final state = lock.state.watch(context);
    return ColoredBox(
      color: context.colors.page,
      child: FcBarePage(
        // A visit to another app is over in a moment, and this page as well.
        child: state.door != Door.closed
            ? const SizedBox.expand()
            : CustomScrollView(
                primary: false,
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding:
                          MediaQuery.paddingOf(context) +
                          const EdgeInsets.all(FcSpace.x6),
                      child: _content(context, state),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _content(BuildContext context, DoorState state) {
    final words = context.words;
    final isGone = state.trouble == LockTrouble.noLock;
    final text = switch (state.trouble) {
      LockTrouble.noLock => words.bootLockGoneText,
      LockTrouble.refused => words.bootLockRefused,
      LockTrouble.failed => words.bootLockFailed,
      null => null,
    };
    void unlock() => unawaited(lock.unlock(words.bootLockReason));
    return Column(
      children: [
        const Spacer(flex: 2),
        const ExcludeSemantics(
          child: AgentOrb(hue: AgentHue.wing, size: _orb),
        ),
        const SizedBox(height: FcSpace.x6),
        _Narrow(
          child: Semantics(
            header: true,
            child: isGone
                ? WholeWords(
                    words.bootLockGoneTitle,
                    textAlign: TextAlign.center,
                    style: context.type.title,
                  )
                // A name is one word, also in the largest text.
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: WholeWords(
                      'FlutterClaw',
                      style: context.type.largeTitle,
                    ),
                  ),
          ),
        ),
        if (text != null) ...[
          const SizedBox(height: FcSpace.x3),
          _Narrow(
            child: Semantics(
              liveRegion: true,
              child: WholeWords(
                text,
                textAlign: TextAlign.center,
                style: context.type.callout.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ),
          ),
        ],
        const Spacer(flex: 3),
        const SizedBox(height: FcSpace.x8),
        if (isGone) ...[
          if (lock.setUpScreenLock case final setUp?) ...[
            _Narrow(
              child: FcButton(
                label: words.bootLockSetUp,
                size: FcButtonSize.large,
                expand: true,
                onPressed: () => unawaited(setUp()),
              ),
            ),
            const SizedBox(height: FcSpace.x2),
          ],
          _Narrow(
            child: FcButton(
              label: words.bootLockWithout,
              kind: lock.setUpScreenLock == null
                  ? FcButtonKind.secondary
                  : FcButtonKind.plain,
              size: FcButtonSize.large,
              expand: true,
              onPressed: () =>
                  unawaited(lock.openWithoutLock(words.bootLockReason)),
            ),
          ),
        ] else
          _Narrow(
            child: FcButton(
              label: words.bootLockUnlock,
              size: FcButtonSize.large,
              expand: true,
              autofocus: true,
              onPressed: state.isAsking ? null : unlock,
            ),
          ),
      ],
    );
  }
}

class _Narrow extends StatelessWidget {
  const _Narrow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: LockPage._button),
    child: child,
  );
}
