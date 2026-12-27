import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'attachment.dart';

/// Fills its space with the picture of [attachment], decoded no larger than it is
/// shown.
class Picture extends StatelessWidget {
  const Picture({
    required this.attachment,
    this.fit = BoxFit.cover,
    this.label,
    super.key,
  });

  final FcAttachment attachment;
  final BoxFit fit;

  /// For screen readers, in place of the name. Empty says nothing.
  final String? label;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final ratio = MediaQuery.devicePixelRatioOf(context);
      final box = constraints.biggest;
      // The side that is cut off must still be sharp.
      final size = attachment.size;
      var width = box.width;
      if (size != null && fit == BoxFit.cover && !size.isEmpty) {
        width =
            applyBoxFit(fit, size, box).destination.width *
            (size.width / applyBoxFit(fit, size, box).source.width);
      }
      return Image(
        image: ResizeImage.resizeIfNeeded(
          width.isFinite ? (width * ratio).ceil() : null,
          null,
          attachment.image!,
        ),
        fit: fit,
        width: box.width,
        height: box.height,
        semanticLabel: label ?? attachment.name,
        excludeFromSemantics: label?.isEmpty ?? false,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronous) => wasSynchronous
            ? child
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: context.fc.motion.duration(FcMove.fade),
                child: child,
              ),
        errorBuilder: (context, _, _) => Semantics(
          label: context.chatStrings.missingImage,
          child: Center(
            child: FcIconView(FcIcon.image, color: context.colors.textTertiary),
          ),
        ),
      );
    },
  );
}
