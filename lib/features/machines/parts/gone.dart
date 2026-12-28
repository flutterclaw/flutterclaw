import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// Of a machine that was removed on another page, or by a link to one that
/// never was.
class MachineGonePage extends StatelessWidget {
  const MachineGonePage({
    required this.title,
    required this.onClose,
    super.key,
  });

  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcPage(
      title: title,
      grouped: true,
      leading: FcBarItem(
        id: 'close',
        label: words.appClose,
        icon: FcIcon.close,
        onPressed: onClose,
      ),
      child: SingleChildScrollView(
        child: FcEmpty(
          icon: FcIcon.computer,
          title: words.machinesGone,
          text: words.machinesGoneWhy,
        ),
      ),
    );
  }
}
