import 'package:flutter/widgets.dart';

import '../../foundation/colors.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'code_block.dart';
import 'diff_lines.dart';
import 'excerpt.dart';
import 'well_header.dart';

/// The changes to files: added lines green with a plus, removed lines red with a
/// minus.
class FcDiff extends StatefulWidget {
  const FcDiff({
    required this.patch,
    this.title,
    this.preview = 16,
    this.id,
    super.key,
  });

  /// In the unified format.
  final String patch;

  /// The name of the file, if [patch] does not say it.
  final String? title;

  /// Lines per file that are shown before "Show all". Null shows them all.
  final int? preview;

  /// Remembers inside of a transcript whether everything is shown.
  final Object? id;

  @override
  State<FcDiff> createState() => _FcDiffState();
}

class _FcDiffState extends State<FcDiff> {
  late var _files = readDiff(widget.patch);

  @override
  void didUpdateWidget(FcDiff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.patch != widget.patch) _files = readDiff(widget.patch);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: FcSpace.x2,
    children: [
      for (final (index, file) in _files.indexed)
        _File(
          file: file,
          title: file.name.isEmpty
              ? widget.title ?? context.chatStrings.code
              : file.name,
          preview: widget.preview,
          id: widget.id == null ? null : (widget.id, index),
          patch: widget.patch,
        ),
    ],
  );
}

class _File extends StatelessWidget {
  const _File({
    required this.file,
    required this.title,
    required this.preview,
    required this.id,
    required this.patch,
  });

  final DiffFile file;
  final String title;
  final int? preview;
  final Object? id;
  final String patch;

  String _text() =>
      [for (final (:kind, :text) in file.lines) '${_sign(kind)}$text']
          .join('\n');

  static String _sign(DiffKind kind) => switch (kind) {
    DiffKind.added => '+',
    DiffKind.removed => '-',
    DiffKind.same => ' ',
    DiffKind.place => '',
  };

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final colors = context.colors;
    Widget count(String text, String label, FcTone tone) => Text(
      text,
      textDirection: TextDirection.ltr,
      semanticsLabel: label,
      style: context.type.caption.copyWith(
        color: colors.tone(tone).ink,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return Semantics(
      container: true,
      child: CodeWell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            WellHeader(
              label: title,
              copy: () => patch,
              extra: Row(
                mainAxisSize: MainAxisSize.min,
                textDirection: TextDirection.ltr,
                spacing: 6,
                children: [
                  if (file.added > 0)
                    count(
                      '+${file.added}',
                      words.addedLines(file.added),
                      FcTone.success,
                    ),
                  if (file.removed > 0)
                    count(
                      // A true minus is as wide as the plus.
                      '\u2212${file.removed}',
                      words.removedLines(file.removed),
                      FcTone.danger,
                    ),
                ],
              ),
            ),
            Excerpt(
              id: id,
              lines: file.lines.length,
              preview: preview,
              title: title,
              text: _text,
              builder: (context, count) =>
                  _Lines(lines: file.lines.take(count).toList()),
            ),
          ],
        ),
      ),
    );
  }
}

class _Lines extends StatelessWidget {
  const _Lines({required this.lines});

  final List<DiffLine> lines;

  @override
  Widget build(BuildContext context) {
    // One paragraph per run of lines that look the same.
    final runs = <(DiffKind, List<String>)>[];
    for (final (:kind, :text) in lines) {
      if (runs.isEmpty || runs.last.$1 != kind) runs.add((kind, []));
      runs.last.$2.add(text);
    }
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Padding(
        padding: const EdgeInsets.only(bottom: FcSpace.x2),
        child: LayoutBuilder(
          builder: (context, constraints) => SideScroll(
            // The ground of a line reaches over the whole width, however short
            // the line is.
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: IntrinsicWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (kind, texts) in runs) _Run(kind, texts),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Run extends StatelessWidget {
  const _Run(this.kind, this.lines);

  final DiffKind kind;
  final List<String> lines;

  static ({Color? ground, Color ink, Color sign}) _looks(
    FcColors colors,
    DiffKind kind,
  ) {
    ({Color? ground, Color ink, Color sign}) tinted(FcTone tone) {
      final tint = colors.tone(tone);
      return (ground: tint.container, ink: tint.onContainer, sign: tint.ink);
    }

    return switch (kind) {
      DiffKind.added => tinted(FcTone.success),
      DiffKind.removed => tinted(FcTone.danger),
      DiffKind.same => (
        ground: null,
        ink: colors.text,
        sign: colors.textSecondary,
      ),
      DiffKind.place => (
        ground: null,
        ink: colors.textSecondary,
        sign: colors.textSecondary,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final looks = _looks(context.colors, kind);
    final style = context.type.code.copyWith(color: looks.ink);
    final sign = switch (kind) {
      DiffKind.added => '+',
      DiffKind.removed => '\u2212',
      _ => ' ',
    };
    if (kind == DiffKind.place) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(FcSpace.x3, 6, FcSpace.x3, 6),
        child: Text(
          lines.map((line) => line.isEmpty ? '\u2026' : line).join('\n'),
          softWrap: false,
          style: context.type.caption.copyWith(color: looks.ink),
        ),
      );
    }
    return ColoredBox(
      color: looks.ground ?? context.colors.well.withValues(alpha: 0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: FcSpace.x3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Not selected together with the code.
            SelectionContainer.disabled(
              child: Text(
                List.filled(lines.length, '$sign ').join('\n'),
                softWrap: false,
                style: style.copyWith(color: looks.sign),
              ),
            ),
            Text(lines.join('\n'), softWrap: false, style: style),
          ],
        ),
      ),
    );
  }
}
