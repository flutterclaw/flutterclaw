import 'package:flutter/widgets.dart';

/// Text in one line that becomes smaller before it is cut, but not smaller than
/// it is without the setting for large text.
///
/// For the few controls that lie over what is read, such as the field at the
/// bottom of a page: with the largest letters every line of theirs covers two of
/// the page. Text of a page wraps.
class FcOneLine extends StatelessWidget {
  const FcOneLine(this.text, {this.style, super.key});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: roomForLarge(context, room)),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    ),
  );

  /// How wide a line in large text may be if it is made to fit [room].
  static double roomForLarge(BuildContext context, BoxConstraints room) {
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    return room.maxWidth * (scale < 1 ? 1 : scale);
  }
}
