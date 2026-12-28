import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'links.dart';

/// Shows what a report would contain, before anything leaves the phone.
Future<void> showReportSheet(BuildContext context) => showFcSheet<void>(
  context,
  title: context.words.settingsHelpReport,
  initial: 0.85,
  builder: (context) => const _Report(),
);

class _Report extends ConsumerWidget {
  const _Report();

  /// The part of the log that is shown. All of it is shared.
  static const int _lines = 40;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final facts = ref.watch(factsProvider);
    final log = ref.watch(logProvider);
    final outside = ref.watch(outsideProvider);
    // Facts for whoever reads it, the same in every language.
    final head =
        'FlutterClaw ${facts.version} (${facts.build}) · '
        '${facts.isAndroid ? 'Android' : 'iOS'} ${facts.systemVersion}';
    final lines = log.lines.length;
    final shown = [
      head,
      for (final line in log.lines.skip(lines > _lines ? lines - _lines : 0))
        '${line.level.name} ${line.source}: ${line.text}',
    ].join('\n');
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        FcWidth.of(context).margin,
        FcSpace.x2,
        FcWidth.of(context).margin,
        FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x4,
        children: [
          WholeWords(
            words.settingsReportText,
            style: context.type.callout.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
          FcWell(
            child: Text(
              shown,
              style: context.type.code,
              textDirection: TextDirection.ltr,
            ),
          ),
          Builder(
            builder: (button) => FcButton(
              label: words.settingsReportShare,
              icon: FcIcon.share,
              size: FcButtonSize.large,
              expand: true,
              onPressed: () =>
                  unawaited(shareText(button, outside, '$head\n${log.text}')),
            ),
          ),
          FcButton(
            label: words.settingsReportIssue,
            kind: FcButtonKind.plain,
            expand: true,
            onPressed: () => unawaited(browse(context, outside, Links.issues)),
          ),
        ],
      ),
    );
  }
}
