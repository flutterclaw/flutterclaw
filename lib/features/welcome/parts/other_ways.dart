import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// How else one can begin.
enum OtherWay {
  /// From another phone, or from this one before it was erased.
  backup,

  /// The user has agents on another machine already.
  machine,

  /// Without anything.
  lookAround,
}

/// Null when the sheet was closed.
Future<OtherWay?> showOtherWays(BuildContext context) => showFcSheet<OtherWay>(
  context,
  title: context.words.welcomeOtherWays,
  scrolls: false,
  builder: (context) => const _OtherWays(),
);

class _OtherWays extends StatelessWidget {
  const _OtherWays();

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
        ),
        child: FcSection(
          children: [
            for (final (way, icon, title, about) in [
              (
                OtherWay.backup,
                FcIcon.unarchive,
                words.settingsStorageBringBack,
                words.welcomeBackupAbout,
              ),
              (
                OtherWay.machine,
                FcIcon.computer,
                words.welcomeHaveServer,
                words.welcomeHaveServerAbout,
              ),
              (
                OtherWay.lookAround,
                FcIcon.search,
                words.welcomeLookAround,
                words.welcomeLookAroundAbout,
              ),
            ])
              FcRow(
                icon: icon,
                title: title,
                subtitle: about,
                onTap: () => Navigator.pop(context, way),
              ),
          ],
        ),
      ),
    );
  }
}
