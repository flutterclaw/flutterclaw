import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// A code that the user types in on the page of a company.
class CodeCard extends StatelessWidget {
  const CodeCard(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    return FcCard(
      child: Center(
        child: WholeWords(
          code,
          textDirection: TextDirection.ltr,
          style: type.title.copyWith(
            fontFamily: type.code.fontFamily,
            fontFamilyFallback: type.code.fontFamilyFallback,
            color: context.colors.text,
          ),
        ),
      ),
    );
  }
}
