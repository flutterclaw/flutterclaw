import 'package:flutter/widgets.dart';

import 'controller.dart';
import 'position.dart';

/// Makes the position of a transcript, at the place where the reader was.
final class TranscriptScroll extends ScrollController {
  TranscriptScroll(this.onSettled);

  final VoidCallback onSettled;
  FcReadingPlace? opening;
  double topInset = 0;

  double pixelsFor(FcReadingPlace place) => -topInset - place.offset;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final position = TranscriptPosition(
      physics: physics,
      context: context,
      onSettled: onSettled,
      oldPosition: oldPosition,
    )..topInset = topInset;
    if (oldPosition == null && opening != null) {
      position.open(pixelsFor(opening!));
    }
    return position;
  }
}
