import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../markdown/direction.dart';
import '../quiet.dart';
import '../strings.dart';
import '../work/foldable.dart';
import 'dock.dart';

/// A message that waits until the agent has finished what it does.
@immutable
final class FcQueued {
  const FcQueued({required this.id, required this.text, this.detail});

  final String id;

  /// Empty for files alone.
  final String text;

  /// "2 files".
  final String? detail;
}

/// "2 queued" above the composer. Opens to the messages, each with what can be done
/// with it. A single one is shown at once.
class FcQueueStrip extends StatelessWidget {
  const FcQueueStrip({
    required this.messages,
    this.onEdit,
    this.onSendNow,
    this.onDelete,
    this.paused = false,
    this.onResume,
    this.onDiscard,
    super.key,
  }) : assert(messages.length > 0, 'Nothing is queued');

  final List<FcQueued> messages;

  /// Takes it out of the queue and back into the composer.
  final ValueChanged<String>? onEdit;

  /// Does not wait for the current work.
  final ValueChanged<String>? onSendNow;
  final ValueChanged<String>? onDelete;

  /// The user has stopped the work. The rest waits until they say what to do.
  final bool paused;
  final VoidCallback? onResume;

  /// Deletes all.
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    if (paused) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Title(
            text: '${words.queued(messages.length)} · ${words.queuePaused}',
            icon: FcIcon.pause,
          ),
          for (final message in messages) _Row(strip: this, message: message),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FcSpace.x2),
            child: Wrap(
              children: [
                FcButton(
                  label: words.resume,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  tint: AgentTint.of(context),
                  onPressed: onResume,
                ),
                FcButton(
                  label: words.discard,
                  kind: FcButtonKind.plain,
                  size: FcButtonSize.small,
                  tint: quietTint(context.colors),
                  onPressed: onDiscard,
                ),
              ],
            ),
          ),
        ],
      );
    }
    if (messages.length == 1) {
      return _Row(strip: this, message: messages.single, alone: true);
    }
    return Foldable(
      header: (context, open, toggle) => _Title(
        text: words.queued(messages.length),
        icon: FcIcon.queue,
        open: open,
        onTap: toggle,
      ),
      body: (context) => Column(
        children: [
          for (final message in messages) _Row(strip: this, message: message),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.text, required this.icon, this.open, this.onTap});

  final String text;
  final FcIcon icon;
  final bool? open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      FoldingLine(icon: icon, text: text, open: open, onTap: onTap);
}

class _Row extends StatelessWidget {
  const _Row({required this.strip, required this.message, this.alone = false});

  final FcQueueStrip strip;
  final FcQueued message;

  /// Without a title above it, so it says itself that it waits.
  final bool alone;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final colors = context.colors;
    final type = context.type;
    final text = message.text.isEmpty
        ? message.detail ?? words.message
        : message.text;
    final detail = message.text.isEmpty ? null : message.detail;
    VoidCallback? run(ValueChanged<String>? callback) =>
        callback == null ? null : () => callback(message.id);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NaturalText(
          text,
          maxLines: 2,
          style: type.callout.copyWith(color: colors.text),
        ),
        if (alone || detail != null)
          WholeWords(
            [if (alone) words.queued(1), ?detail].join(' · '),
            style: type.footnote.copyWith(color: colors.textSecondary),
          ),
      ],
    );
    return DockLine(
      icon: alone ? FcIcon.queue : FcIcon.message,
      trailing: FcIconButton(
        icon: FcIcon.more,
        label: context.strings.more,
        tint: quietTint(colors),
        onPressed: null,
        menu: [
          if (strip.onSendNow != null)
            FcAction(
              label: words.sendNow,
              icon: FcIcon.steer,
              onSelected: run(strip.onSendNow),
            ),
          if (strip.onEdit != null)
            FcAction(
              label: words.edit,
              icon: FcIcon.edit,
              onSelected: run(strip.onEdit),
            ),
          if (strip.onDelete != null)
            FcAction(
              label: words.discard,
              icon: FcIcon.delete,
              destructive: true,
              section: 1,
              onSelected: run(strip.onDelete),
            ),
        ],
      ),
      child: MergeSemantics(
        child: Semantics(
          container: true,
          button: strip.onEdit == null ? null : true,
          onTapHint: strip.onEdit == null ? null : words.edit,
          onTap: run(strip.onEdit),
          child: TappableSurface(
            color: colors.raised.withValues(alpha: 0),
            radius: FcSpace.x2,
            onTap: run(strip.onEdit),
            child: content,
          ),
        ),
      ),
    );
  }
}
