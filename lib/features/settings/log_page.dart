import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart' show Level;

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/services/log_book.dart';
import '../../words/words.dart';
import 'links.dart';

enum _Filter { all, warnings, errors }

/// What happened inside of the app.
class LogPage extends ConsumerStatefulWidget {
  const LogPage({super.key});

  @override
  ConsumerState<LogPage> createState() => _LogPageState();
}

class _LogPageState extends ConsumerState<LogPage> {
  _Filter _filter = _Filter.all;

  bool _shows(LogLine line) => switch (_filter) {
    _Filter.all => true,
    _Filter.warnings => line.level >= Level.WARNING,
    _Filter.errors => line.level >= Level.SEVERE,
  };

  String _text(List<LogLine> newestFirst) => [
    for (final line in newestFirst.reversed)
      '${line.at.toIso8601String()} ${line.level.name} ${line.source}: '
          '${line.text}',
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final log = ref.watch(logProvider);
    final margin = FcWidth.of(context).margin;
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final lines = [
          for (final line in log.lines.reversed)
            if (_shows(line)) line,
        ];
        return FcPage(
          title: words.settingsLogTitle,
          grouped: true,
          items: [
            FcBarItem(
              id: 'copy',
              label: words.settingsLogCopy,
              icon: FcIcon.copy,
              onPressed: lines.isEmpty
                  ? null
                  : () => unawaited(copyText(context, _text(lines))),
            ),
            FcBarItem(
              id: 'share',
              label: words.settingsLogShare,
              icon: FcIcon.share,
              onPressed: lines.isEmpty
                  ? null
                  : () => unawaited(
                      shareText(
                        context,
                        ref.read(outsideProvider),
                        _text(lines),
                      ),
                    ),
            ),
          ],
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, 0),
                child: FcChoice<_Filter>(
                  label: words.settingsLogLevel,
                  options: {
                    _Filter.all: words.settingsLogAll,
                    _Filter.warnings: words.settingsLogWarnings,
                    _Filter.errors: words.settingsLogErrors,
                  },
                  value: _filter,
                  onChanged: (filter) => setState(() => _filter = filter),
                ),
              ),
            ),
            if (lines.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: FcEmpty(
                    icon: FcIcon.history,
                    title: log.lines.isEmpty
                        ? words.settingsLogEmpty
                        : words.settingsLogNothing,
                    text: log.lines.isEmpty ? words.settingsLogEmptyText : null,
                  ),
                ),
              )
            else
              FcSliverSection(
                itemCount: lines.length,
                itemBuilder: (context, index) => _Line(lines[index]),
              ),
            const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
          ],
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.line);

  final LogLine line;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    final quiet = context.type.footnote.copyWith(color: colors.textSecondary);
    final mark = line.level >= Level.SEVERE
        ? (
            FcIcon.failed,
            colors.tone(FcTone.danger).ink,
            words.settingsLogError,
          )
        : line.level >= Level.WARNING
        ? (FcIcon.warning, colors.textSecondary, words.settingsLogWarning)
        : null;
    return FcRowSurface(
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x1,
          children: [
            Row(
              spacing: FcSpace.x2,
              children: [
                if (mark case (final icon, final color, final label))
                  FcIconView(
                    icon,
                    size: FcSpace.x4,
                    color: color,
                    label: label,
                  ),
                Text(When.of(context).time(line.at), style: quiet),
                Expanded(
                  child: Text(
                    line.source,
                    style: quiet,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.start,
                  ),
                ),
              ],
            ),
            Text(
              line.text,
              style: context.type.code,
              textDirection: TextDirection.ltr,
            ),
          ],
        ),
      ),
    );
  }
}
