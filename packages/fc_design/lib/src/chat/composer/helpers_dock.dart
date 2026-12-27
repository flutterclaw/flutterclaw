import 'package:flutter/widgets.dart';

import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/identity/agent_orb.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../strings.dart';
import '../work/foldable.dart';
import '../work/time_text.dart';
import 'dock.dart';

/// Something that works for this chat in the background: another agent or a process.
@immutable
final class FcHelper {
  const FcHelper({
    required this.id,
    required this.name,
    this.activity,
    this.startedAt,
    this.hue,
    this.icon = FcIcon.helper,
    this.state = OrbState.working,
  });

  final String id;

  /// What it is to do: "Compare hotel prices".
  final String name;

  /// What it did last: "Read 3 pages", "No progress for 7 min".
  final String? activity;
  final DateTime? startedAt;

  /// Shows its orb. Without a hue it is a process and has [icon].
  final AgentHue? hue;
  final FcIcon icon;
  final OrbState state;
}

/// "2 helpers" above the composer. Opens to what each of them does.
class FcHelpersDock extends StatelessWidget {
  const FcHelpersDock({
    required this.label,
    required this.helpers,
    this.onOpen,
    this.onSteer,
    this.onStop,
    super.key,
  });

  /// "2 helpers · 1 process running".
  final String label;
  final List<FcHelper> helpers;

  /// Shows what a helper has done so far.
  final ValueChanged<String>? onOpen;
  final ValueChanged<String>? onSteer;
  final ValueChanged<String>? onStop;

  @override
  Widget build(BuildContext context) => Foldable(
    header: (context, open, toggle) => FoldingLine(
      icon: FcIcon.helper,
      leading: _Orbs(helpers),
      text: label,
      open: open,
      onTap: toggle,
    ),
    // Many helpers would push the chat out of the screen.
    body: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.3,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final helper in helpers) _Row(dock: this, helper: helper),
          ],
        ),
      ),
    ),
  );
}

/// Up to three orbs that overlap.
class _Orbs extends StatelessWidget {
  const _Orbs(this.helpers);

  final List<FcHelper> helpers;

  @override
  Widget build(BuildContext context) {
    final size = symbolSize(context, 20);
    final hues = [for (final helper in helpers) ?helper.hue].take(3).toList();
    if (hues.isEmpty) {
      return FcIconView(
        FcIcon.helper,
        size: size,
        color: context.colors.textSecondary,
      );
    }
    final step = size * 0.6;
    return SizedBox(
      width: size + step * (hues.length - 1),
      height: size,
      child: Stack(
        children: [
          for (final (index, hue) in hues.indexed.toList().reversed)
            PositionedDirectional(
              start: index * step,
              child: AgentOrb(hue: hue, size: size),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.dock, required this.helper});

  final FcHelpersDock dock;
  final FcHelper helper;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final colors = context.colors;
    final type = context.type;
    final quiet = type.footnote.copyWith(color: colors.textSecondary);
    final size = symbolSize(context, 24);
    VoidCallback? run(ValueChanged<String>? callback) =>
        callback == null ? null : () => callback(helper.id);
    final activity = helper.activity;
    return DockLine(
      icon: helper.icon,
      leading: helper.hue == null
          ? null
          : AgentOrb(hue: helper.hue!, size: size, state: helper.state),
      trailing: dock.onSteer == null && dock.onStop == null
          ? null
          : FcIconButton(
              icon: FcIcon.more,
              label: words.moreOptions,
              tint: quietTint(colors),
              onPressed: null,
              menu: [
                if (dock.onSteer != null)
                  FcAction(
                    label: words.steer,
                    icon: FcIcon.steer,
                    onSelected: run(dock.onSteer),
                  ),
                if (dock.onStop != null)
                  FcAction(
                    label: words.stop,
                    icon: FcIcon.stop,
                    onSelected: run(dock.onStop),
                  ),
              ],
            ),
      child: MergeSemantics(
        child: Semantics(
          container: true,
          button: dock.onOpen == null ? null : true,
          onTap: run(dock.onOpen),
          child: TappableSurface(
            color: colors.raised.withValues(alpha: 0),
            radius: FcSpace.x2,
            onTap: run(dock.onOpen),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  helper.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: type.callout.copyWith(color: colors.text),
                ),
                if (activity != null || helper.startedAt != null)
                  Row(
                    children: [
                      if (activity != null)
                        Flexible(
                          child: Text(
                            activity,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: quiet,
                          ),
                        ),
                      if (helper.startedAt case final start?)
                        TimeText(
                          since: start,
                          prefix: activity == null ? '' : ' · ',
                          style: quiet,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
