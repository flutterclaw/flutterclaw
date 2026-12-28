import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// What the sheets about a copy of all data have in common.
class TransferBody extends StatelessWidget {
  const TransferBody({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      FcWidth.of(context).margin,
      FcSpace.x2,
      FcWidth.of(context).margin,
      FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x4,
      children: children,
    ),
  );
}

class TransferNote extends StatelessWidget {
  const TransferNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => WholeWords(
    text,
    style: context.type.callout.copyWith(color: context.colors.textSecondary),
  );
}

class TransferProgress extends StatelessWidget {
  const TransferProgress({required this.done, required this.label, super.key});

  final double done;
  final String label;

  @override
  Widget build(BuildContext context) => TransferBody(
    children: [
      const SizedBox(height: FcSpace.x4),
      WholeWords(
        label,
        style: context.type.headline,
        textAlign: TextAlign.center,
      ),
      FcProgress(value: done, label: label),
      const SizedBox(height: FcSpace.x8),
    ],
  );
}
