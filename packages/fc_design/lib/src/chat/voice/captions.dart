import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../markdown/direction.dart';
import '../strings.dart';

/// One thing that was said.
@immutable
final class FcCaption {
  const FcCaption(this.text, {this.isUser = false});

  final String text;
  final bool isUser;
}

/// What is being said, below the orb. Once there is no more room the newest words are
/// at the bottom, and what scrolls away fades out at the top.
class CaptionsView extends StatelessWidget {
  const CaptionsView(
    this.captions, {
    this.alignment = Alignment.topCenter,
    super.key,
  });

  final List<FcCaption> captions;
  final Alignment alignment;

  static const double _fade = FcSpace.x5;

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: FcSpace.form),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (area) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Color(0x00000000), Color(0xFF000000)],
          stops: [0, (_fade / area.height).clamp(0, 1)],
        ).createShader(area),
        child: ListView.separated(
          reverse: true,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: _fade),
          itemCount: captions.length,
          separatorBuilder: (_, _) => const SizedBox(height: FcSpace.x4),
          itemBuilder: (context, index) => _Caption(
            captions[captions.length - 1 - index],
            isNow: index == 0,
          ),
        ),
      ),
    ),
  );
}

class _Caption extends StatelessWidget {
  const _Caption(this.caption, {required this.isNow});

  final FcCaption caption;
  final bool isNow;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final style = caption.isUser ? fc.type.body : fc.type.heading;
    return Semantics(
      container: true,
      label: caption.isUser ? context.chatStrings.you : null,
      child: Text(
        caption.text,
        textAlign: TextAlign.center,
        textDirection: textDirectionOf(
          caption.text,
          Directionality.of(context),
        ),
        style: style.copyWith(
          color: isNow ? fc.colors.text : fc.colors.textSecondary,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
