import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// One value that can be chosen in a sheet.
typedef Choice<T> = ({T value, String title, String? subtitle});

/// Lets the user choose one of [choices], which may be many. Completes with the
/// chosen one in a record, so that a null value can be told from no choice.
Future<({T value})?> showChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required List<Choice<T>> choices,
  required T chosen,
}) => showFcSheet(
  context,
  title: title,
  builder: (context) => CustomScrollView(
    slivers: [
      FcSliverSection(
        itemCount: choices.length,
        itemBuilder: (context, index) {
          final choice = choices[index];
          return FcCheckRow.single(
            title: choice.title,
            subtitle: choice.subtitle,
            selected: choice.value == chosen,
            onTap: () => Navigator.pop(context, (value: choice.value)),
          );
        },
      ),
      const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
    ],
  ),
);
