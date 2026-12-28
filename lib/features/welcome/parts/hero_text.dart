import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// The title of a page of the first start. Somebody who needs large text can read
/// a smaller one just as well, and sees more than the title then.
TextStyle heroOf(BuildContext context) {
  final type = context.type;
  final isLarge = MediaQuery.textScalerOf(context).scale(1) > 1.5;
  return (isLarge ? type.title : type.hero).copyWith(
    color: context.colors.text,
  );
}
