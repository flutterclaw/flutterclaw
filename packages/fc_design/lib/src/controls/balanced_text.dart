import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../foundation/direction.dart';
import '../foundation/whole_words.dart';

/// Centered text whose lines are about equally long, so that no word stands
/// alone in the last one. For titles and sentences, not for paragraphs.
class FcBalancedText extends StatelessWidget {
  const FcBalancedText(this.text, {this.style, super.key});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => _Balanced(
    child: WholeWords(
      text,
      textAlign: TextAlign.center,
      // An address or a name, unless a letter is written like the app.
      textDirection: labelDirectionOf(text, Directionality.of(context)),
      style: style,
    ),
  );
}

class _Balanced extends SingleChildRenderObjectWidget {
  const _Balanced({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBalanced();
}

/// Gives its child the narrowest width at which it is not higher than at the
/// whole one.
class _RenderBalanced extends RenderShiftedBox {
  _RenderBalanced() : super(null);

  static const double _precision = 4;

  BoxConstraints _balance(BoxConstraints constraints) {
    final child = this.child!;
    final most = constraints.maxWidth;
    if (!most.isFinite) return constraints;
    double heightAt(double width) =>
        child.getDryLayout(BoxConstraints(maxWidth: width)).height;
    final height = heightAt(most);
    if (height <= heightAt(double.infinity)) return constraints.loosen();
    // Below the longest word, a word would be broken.
    var low = child.getMinIntrinsicWidth(double.infinity).clamp(most / 2, most);
    var high = most;
    while (high - low > _precision) {
      final middle = (low + high) / 2;
      heightAt(middle) > height ? low = middle : high = middle;
    }
    return constraints.loosen().copyWith(maxWidth: high);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(child!.getDryLayout(_balance(constraints)));

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => child!.getDryBaseline(_balance(constraints), baseline);

  @override
  void performLayout() {
    final child = this.child!
      ..layout(_balance(constraints), parentUsesSize: true);
    size = constraints.constrain(child.size);
    // A parent that asks for a width gets it, with the text in its middle.
    (child.parentData! as BoxParentData).offset = Offset(
      (size.width - child.size.width) / 2,
      0,
    );
  }
}
