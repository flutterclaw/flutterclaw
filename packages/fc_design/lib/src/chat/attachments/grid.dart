import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../controls/pressable.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../strings.dart';
import 'attachment.dart';
import 'file_card.dart';
import 'picture.dart';
import 'voice_message.dart';

/// The pictures of a message: one in its own shape, several as tiles of the same
/// size, at most four of them, with the number of the others on the last one.
/// Everything else is listed below as cards, and recordings as bubbles of their own.
class FcAttachmentGrid extends StatelessWidget {
  const FcAttachmentGrid({
    required this.attachments,
    required this.onOpen,
    this.alignment = AlignmentDirectional.centerStart,
    super.key,
  });

  final List<FcAttachment> attachments;

  /// Gets the one that was tapped.
  final ValueChanged<FcAttachment>? onOpen;

  /// The end for messages of the user.
  final AlignmentGeometry alignment;

  static const _gap = 3.0;
  static const double _widest = 320;
  static const double _highest = 340;

  @override
  Widget build(BuildContext context) {
    final pictures = [
      for (final one in attachments)
        if (one.isPicture) one,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: FcSpace.x2,
      children: [
        if (pictures.isNotEmpty)
          Align(
            alignment: alignment,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _widest),
              child: ClipPath(
                clipper: ShapeBorderClipper(
                  shape: context.fc.shape.rounded(context.fc.shape.bubble),
                ),
                child: pictures.length == 1
                    ? _single(context, pictures.single)
                    : _tiles(context, pictures),
              ),
            ),
          ),
        for (final one in attachments)
          if (!one.isPicture)
            Align(
              alignment: alignment,
              heightFactor: 1,
              child: switch (one.sound) {
                final sound? => FcVoiceMessage(
                  attachment: one,
                  sound: sound,
                  place: FcVoicePlace.said,
                ),
                null => FcFileCard(
                  attachment: one,
                  onOpen: onOpen == null ? null : () => onOpen!(one),
                ),
              },
            ),
      ],
    );
  }

  Widget _single(BuildContext context, FcAttachment picture) {
    final size = picture.size;
    // Very long and very wide ones are cut; the whole picture is a tap away.
    final ratio = size == null || size.isEmpty
        ? 4 / 3
        : size.aspectRatio.clamp(0.6, 2.4);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: math.min(
          _highest * ratio,
          size == null || size.isEmpty ? _widest : math.max(size.width, 96),
        ),
      ),
      child: AspectRatio(
        aspectRatio: ratio,
        child: _Tile(attachment: picture, onOpen: onOpen, label: picture.name),
      ),
    );
  }

  Widget _tiles(BuildContext context, List<FcAttachment> pictures) {
    final shown = pictures.take(4).toList();
    final more = pictures.length - shown.length;
    Widget tile(int index) => _Tile(
      attachment: shown[index],
      onOpen: onOpen,
      more: index == shown.length - 1 ? more : 0,
      label:
          '${shown[index].name}, '
          '${context.chatStrings.imageOf(index + 1, pictures.length)}',
    );
    Widget pair(int a, int b) => Row(
      spacing: _gap,
      children: [
        for (final index in [a, b])
          Expanded(child: AspectRatio(aspectRatio: 1, child: tile(index))),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: _gap,
      children: switch (shown.length) {
        2 => [pair(0, 1)],
        3 => [AspectRatio(aspectRatio: 16 / 10, child: tile(0)), pair(1, 2)],
        _ => [pair(0, 1), pair(2, 3)],
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.attachment,
    required this.onOpen,
    required this.label,
    this.more = 0,
  });

  final FcAttachment attachment;
  final ValueChanged<FcAttachment>? onOpen;
  final String label;
  final int more;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final onTap = onOpen == null ? null : () => onOpen!(attachment);
    return Semantics(
      container: true,
      image: true,
      button: onTap != null ? true : null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        builder: (context, state) => FocusRing(
          visible: state.focused,
          radius: FcSpace.x2,
          isOnPicture: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: colors.well),
              Picture(attachment: attachment, label: ''),
              if (state.pressed) ColoredBox(color: colors.pressed),
              if (more > 0)
                ColoredBox(
                  color: colors.scrim.withValues(alpha: 0.5),
                  child: Center(
                    child: WholeWords(
                      '+$more',
                      style: context.type.title.copyWith(
                        // White, on a dark veil in both appearances.
                        color: colors.isDark ? colors.text : colors.page,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
