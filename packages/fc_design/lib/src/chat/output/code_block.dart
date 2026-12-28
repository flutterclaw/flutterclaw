import 'package:flutter/widgets.dart';

import '../../controls/ground.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'code_text.dart';
import 'excerpt.dart';
import 'languages.dart';
import 'lasting_head.dart';
import 'well_header.dart';

/// Code in a well, with its language and a button that copies it. Wide lines
/// scroll sideways.
class FcCodeBlock extends StatefulWidget {
  const FcCodeBlock({
    required this.code,
    this.language = '',
    this.title,
    this.preview,
    this.id,
    super.key,
  });

  final String code;

  /// The word after the fence, a file extension, or empty.
  final String language;

  /// The name of the file, in place of the language.
  final String? title;

  /// Lines that are shown before "Show all". Null shows them all.
  final int? preview;

  /// Remembers inside of a transcript whether everything is shown.
  final Object? id;

  @override
  State<FcCodeBlock> createState() => _FcCodeBlockState();
}

class _FcCodeBlockState extends State<FcCodeBlock> {
  /// The same widget while more code arrives, so that its button is not built
  /// again for every line.
  WellHeader? _head;

  WellHeader _headFor(String label) => _head?.label == label
      ? _head!
      : _head = WellHeader(label: label, copy: () => widget.code);

  Widget _code(String code) => SideScroll(
    padding: const EdgeInsets.fromLTRB(FcSpace.x3, 0, FcSpace.x3, FcSpace.x3),
    child: CodeText(code: code, language: widget.language),
  );

  @override
  Widget build(BuildContext context) {
    final FcCodeBlock(:code, :language, :title, :preview, :id) = widget;
    final words = context.chatStrings;
    final label =
        title ??
        codeLanguage(language)?.label ??
        (language.isEmpty ? words.code : language);
    final lines = preview == null ? 0 : '\n'.allMatches(code).length + 1;
    return Semantics(
      container: true,
      child: CodeWell(
        child: LastingHead(
          head: _headFor(label),
          body: preview == null
              ? _code(code)
              : Excerpt(
                  id: id,
                  lines: lines,
                  preview: preview,
                  title: label,
                  text: () => code,
                  builder: (context, count) => _code(
                    count == lines
                        ? code
                        : code.split('\n').take(count).join('\n'),
                  ),
                ),
        ),
      ),
    );
  }
}

/// The inset ground of code, output and previews.
class CodeWell extends StatelessWidget {
  const CodeWell({required this.child, this.color, super.key});

  final Widget child;
  final Color? color;

  /// Lower than what it stands on, also on a card.
  static Color groundOf(BuildContext context) {
    final fc = context.fc;
    if (!fc.isApple) return context.wellColor;
    return InCard.of(context) && fc.colors.isDark
        ? fc.colors.fill
        : fc.colors.well;
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: color ?? groundOf(context),
        shape: fc.shape.rounded(
          fc.shape.well,
          side: fc.colors.highContrast
              ? BorderSide(color: fc.colors.outline)
              : BorderSide.none,
        ),
      ),
      child: child,
    );
  }
}

/// Scrolls [child] sideways when it is wider than there is room.
class SideScroll extends StatelessWidget {
  const SideScroll({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.direction = TextDirection.ltr,
    super.key,
  });

  final Widget child;
  final EdgeInsets padding;

  /// On which side it begins. Code begins at the left in every language.
  final TextDirection direction;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: direction,
    child: Align(
      alignment: AlignmentDirectional.topStart,
      heightFactor: 1,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        primary: false,
        padding: padding,
        child: child,
      ),
    ),
  );
}
