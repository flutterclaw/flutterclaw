import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Lets the user choose one of [values], such as an hour. Completes with null
/// when they choose none.
Future<int?> chooseValue(
  BuildContext context, {
  required String title,
  required Iterable<int> values,
  required String Function(int value) label,
  required int chosen,
}) => showFcSheet<int>(
  context,
  title: title,
  scrolls: false,
  builder: (context) => _Values(
    children: [
      for (final value in values)
        FcChip(
          label: label(value),
          selected: value == chosen,
          onTap: () => Navigator.pop(context, value),
        ),
    ],
  ),
);

/// Lets the user choose any number of values, such as days of the month. Every
/// tap is told at once. [builder] shows what is chosen now.
Future<void> chooseSeveral(
  BuildContext context, {
  required String title,
  required Set<int> chosen,
  required ValueChanged<Set<int>> onChanged,
  required Widget Function(
    BuildContext context,
    Set<int> chosen,
    ValueChanged<int> onTap,
  )
  builder,
}) {
  var now = chosen;
  return showFcSheet<void>(
    context,
    title: title,
    scrolls: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(FcSpace.x4),
          child: builder(context, now, (value) {
            setState(
              () => now = now.contains(value)
                  ? now.difference({value})
                  : now.union({value}),
            );
            onChanged(now);
          }),
        ),
      ),
    ),
  );
}

class _Values extends StatelessWidget {
  const _Values({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(FcSpace.x4),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: FcSpace.x2,
        runSpacing: FcSpace.x2,
        children: children,
      ),
    ),
  );
}
