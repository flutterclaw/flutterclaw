import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

/// What only few people need, below one row at the end of a page. Closed, unless
/// something in it needs the user.
class AdvancedFold extends StatefulWidget {
  const AdvancedFold({
    required this.about,
    required this.children,
    this.problem,
    super.key,
  });

  /// Says in a few words what is in it.
  final String about;

  /// What is wrong in it.
  final String? problem;

  /// Sections.
  final List<Widget> children;

  @override
  State<AdvancedFold> createState() => _AdvancedFoldState();
}

class _AdvancedFoldState extends State<AdvancedFold> {
  /// Null until the user has said it.
  bool? _isOpen;

  @override
  Widget build(BuildContext context) {
    final problem = widget.problem;
    final isOpen = _isOpen ?? problem != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FcSection(
          children: [
            FcRow(
              title: context.words.pickAdvanced,
              subtitle: problem ?? widget.about,
              subtitleTone: problem == null ? null : FcTone.needsYou,
              trailing: FcRowArrow.fold(isOpen: isOpen),
              disclosure: false,
              onTap: () => setState(() => _isOpen = !isOpen),
            ),
          ],
        ),
        if (isOpen) ...widget.children,
      ],
    );
  }
}
